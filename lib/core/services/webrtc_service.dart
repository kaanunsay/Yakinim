import 'dart:async';
import 'dart:convert';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';
import '../utils/guvenli.dart';
import 'firebase_service.dart';

/// WebRTC bağlantı durumu
enum WebRtcDurum {
  baglantisiz,
  baglaniyor,
  bagli,
  ekranPaylasiliyor,
  hata,
}

/// Ekran akışı görüntü kalitesi profili
enum VideoKalitesi {
  akici, // 480x864 @ 15fps, ~300 kbps (Düşük gecikme / zayıf ağlar)
  hd,    // 720x1280 @ 24fps, ~800 kbps (Yüksek netlik / küçük yazıları okuma)
}

/// Tek bir eşler arası bağlantının tutulduğu yapı
class _AkrabaBaglantisi {
  final RTCPeerConnection pc;
  RTCDataChannel? dataChannel;
  StreamSubscription? answerSub;
  StreamSubscription? iceSub;
  StreamSubscription? kapatildiSub;

  /// Uzak açıklama (offer/answer) uygulanmadan gelen ICE adayları burada bekler.
  final List<RTCIceCandidate> bekleyenUzakAdaylar = [];
  bool uzakAciklamaVar = false;

  /// Offer Firebase'e yazılmadan üretilen yerel ICE adayları (yaşlı tarafı).
  final List<RTCIceCandidate> bekleyenYerelAdaylar = [];
  bool offerYazildi = false;

  bool kapandi = false;

  _AkrabaBaglantisi({required this.pc});

  Future<void> uzakAdayEkle(RTCIceCandidate aday) async {
    if (!uzakAciklamaVar) {
      bekleyenUzakAdaylar.add(aday);
      return;
    }
    await pc.addCandidate(aday);
  }

  Future<void> bekleyenUzakAdaylariUygula() async {
    uzakAciklamaVar = true;
    final liste = List.of(bekleyenUzakAdaylar);
    bekleyenUzakAdaylar.clear();
    for (final aday in liste) {
      try {
        await pc.addCandidate(aday);
      } catch (e) {
        Guvenli.logla('bekleyen ICE adayı', e);
      }
    }
  }

  Future<void> kapat() async {
    if (kapandi) return;
    kapandi = true;
    await answerSub?.cancel();
    await iceSub?.cancel();
    await kapatildiSub?.cancel();
    try {
      await dataChannel?.close();
    } catch (_) {}
    try {
      await pc.close();
    } catch (_) {}
  }
}

/// WebRTC Servisi — Yakınım Uzaktan Ekran Görüntüleme ve Kontrol
///
/// Yaşlı tarafı (Host, Android):
///   1. [istekleriniDinlemeBaslat] → gelen bağlantı isteğini dinler (aynı anda tek işlem)
///   2. [ekranPaylasimBaslatCoklu] → MediaProjection ile ekranı aktarır
///   3. DataChannel üzerinden gelen jestleri AccessibilityService ile uygular
///
/// Yakın tarafı (Client, Web/Android):
///   1. [izleyiciOlarakBaglan] → offer alır, answer yazar, P2P oturumu başlatır
///   2. [kontrolKomutuGonder] → `tap`, `long_tap`, `swipe`, `scroll`, `key`, `text`
class WebRtcService {
  static const _remoteControlChannel = MethodChannel('yakinim/remote_control');
  static const _mediaProjectionChannel =
      MethodChannel('yakinim/media_projection');

  /// Akraba tarafındaki tek bağlantının anahtarı
  static const _akrabaAnahtar = '_akraba_yerel';

  /// Bu süreden eski bağlantı istekleri yok sayılır (uygulama geç açıldıysa vb.)
  static const _istekGecerlilikMs = 90000;

  // kod → bağlantı nesnesi (yaşlı tarafı) / _akraba_yerel (akraba tarafı)
  static final Map<String, _AkrabaBaglantisi> _baglantiler = {};
  static MediaStream? _localStream;

  // İstek dinleyicileri (yaşlı tarafı)
  static final List<StreamSubscription> _istekSublar = [];
  // Offer bekleme dinleyicisi (akraba tarafı)
  static StreamSubscription? _offerBeklemeSub;

  static final _durumController = StreamController<WebRtcDurum>.broadcast();
  static final _uzakStreamController =
      StreamController<MediaStream?>.broadcast();
  static final _kontrolKomutController =
      StreamController<Map<String, dynamic>>.broadcast();
  static final _pingMsController = StreamController<int?>.broadcast();

  /// Bağlantı durumu stream'i
  static Stream<WebRtcDurum> get durumStream => _durumController.stream;

  /// Akrabanın aldığı uzak video stream'i
  static Stream<MediaStream?> get uzakStreamStream =>
      _uzakStreamController.stream;

  /// Yaşlı cihazda çalıştırılacak kontrol komutları (akrabadan gelir)
  static Stream<Map<String, dynamic>> get kontrolKomutStream =>
      _kontrolKomutController.stream;

  /// Anlık P2P DataChannel gecikmesi (RTT ms)
  static Stream<int?> get pingMsStream => _pingMsController.stream;

  static WebRtcDurum _durum = WebRtcDurum.baglantisiz;
  static MediaStream? _uzakStream;
  static VideoKalitesi _kalite = VideoKalitesi.akici;
  static VideoKalitesi? _aktifStreamKalitesi;
  static int? _sonPingMs;

  // Yaşlı tarafı: aynı anda tek istek işlenir, aynı oturum iki kez işlenmez
  static bool _istekIsleniyor = false;
  static String? _sonIslenenSessionId;
  static ({String kod, Map data, List<String> kodlar})? _bekleyenIstek;

  // Akraba tarafı otomatik yeniden bağlanma (auto-recovery) durumu
  static bool _izleyiciOturumuAktif = false;
  static bool _yenidenBaglanmaSuruyor = false;
  static int _autoReconnectDeneme = 0;
  static const int _maksAutoReconnectDeneme = 3;
  static Timer? _reconnectGraceTimer;

  // TURN/STUN sunucuları (Cloud Function'dan, 1 saat önbellekli)
  static List<Map<String, dynamic>>? _iceOnbellek;
  static DateTime _iceOnbellekZamani = DateTime.fromMillisecondsSinceEpoch(0);

  static WebRtcDurum get durum => _durum;
  static MediaStream? get uzakStream => _uzakStream;
  static VideoKalitesi get kalite => _kalite;
  static int? get sonPingMs => _sonPingMs;

  static void kaliteAyarla(VideoKalitesi yeniKalite) {
    _kalite = yeniKalite;
  }

  /// Gelen signaling kök verisinin geçerli ve beklenen oturuma ait bir SDP offer
  /// içerip içermediğini kontrol eder (bayat offer yarış durumunu önler).
  static bool offerGecerliMi(
    Map? signalingRoot, {
    String? beklenenSessionId,
    int? simdiMs,
  }) {
    if (signalingRoot == null) return false;
    final offer = signalingRoot[AppConstants.sdpOfferKey];
    if (offer is! Map || offer['sdp'] == null || offer['type'] == null) {
      return false;
    }

    if (beklenenSessionId != null && beklenenSessionId.isNotEmpty) {
      final gelenSession = signalingRoot['sessionId']?.toString();
      if (gelenSession != null && gelenSession.isNotEmpty) {
        return gelenSession == beklenenSessionId;
      }
      // Geriye dönük uyumluluk: eski sürüm host sessionId yazmıyorsa zaman damgasına bak
      final zaman = signalingRoot['zaman'];
      if (zaman is num) {
        final now = simdiMs ?? DateTime.now().millisecondsSinceEpoch;
        return (now - zaman.toInt()).abs() <= 30000;
      }
    }
    return true;
  }

  /// Video widget üzerindeki yerel dokunma noktasını letterbox/pillarbox siyah
  /// boşluklarını hesaba katarak 0.0–1.0 aralığında normalize koordinata çevirir.
  static Offset normalizeVideoCoordinate({
    required Offset localPosition,
    required Size widgetSize,
    required double videoWidth,
    required double videoHeight,
  }) {
    if (widgetSize.width <= 0 || widgetSize.height <= 0) {
      return const Offset(0.5, 0.5);
    }
    final double vW = videoWidth > 0 ? videoWidth : 480.0;
    final double vH = videoHeight > 0 ? videoHeight : 864.0;

    final double rWidget = widgetSize.width / widgetSize.height;
    final double rVideo = vW / vH;

    double wRender, hRender;
    double xOffset, yOffset;

    if (rWidget > rVideo) {
      // Geniş ekran: Yanlarda siyah boşluklar (pillarbox) var
      hRender = widgetSize.height;
      wRender = widgetSize.height * rVideo;
      xOffset = (widgetSize.width - wRender) / 2.0;
      yOffset = 0.0;
    } else {
      // Dikey ekran: Üst/altta siyah boşluklar (letterbox) var
      wRender = widgetSize.width;
      hRender = widgetSize.width / rVideo;
      xOffset = 0.0;
      yOffset = (widgetSize.height - hRender) / 2.0;
    }

    final double xRel = (localPosition.dx - xOffset) / wRender;
    final double yRel = (localPosition.dy - yOffset) / hRender;

    return Offset(
      xRel.clamp(0.0, 1.0),
      yRel.clamp(0.0, 1.0),
    );
  }

  // ─── Yardımcılar ────────────────────────────────────────────────────────────

  static DatabaseReference _signalingRef(String eslesmeKodu) {
    return FirebaseService.database.ref(
      '${AppConstants.kullanicilarPath}/$eslesmeKodu/${AppConstants.webrtcPath}',
    );
  }

  static DatabaseReference _istekRef(String eslesmeKodu) {
    return FirebaseService.database.ref(
      '${AppConstants.kullanicilarPath}/$eslesmeKodu/${AppConstants.istekPath}',
    );
  }

  static void _setDurum(WebRtcDurum yeni) {
    _durum = yeni;
    if (!_durumController.isClosed) _durumController.add(yeni);
  }

  static RTCIceCandidate? _adayOku(Object? deger) {
    if (deger is! Map) return null;
    final candidate = deger['candidate'];
    if (candidate is! String) return null;
    final idx = deger['sdpMLineIndex'];
    return RTCIceCandidate(
      candidate,
      deger['sdpMid']?.toString(),
      idx is num ? idx.toInt() : null,
    );
  }

  static Map<String, dynamic> _adayMap(RTCIceCandidate c, String kaynak) => {
        'candidate': c.candidate,
        'sdpMid': c.sdpMid,
        'sdpMLineIndex': c.sdpMLineIndex,
        'kaynak': kaynak,
      };

  /// TURN bilgisini Realtime Database'den okur: `ayarlar/turn`
  /// (kurallar gereği yalnızca bir aileye üye olan cihazlar okuyabilir).
  ///
  /// Beklenen biçim: `{ username, credential, urls: [ "turn:...", ... ] }`
  /// Okunamazsa STUN (+ yedek genel TURN) ile devam edilir.
  static Future<List<Map<String, dynamic>>> _iceSunuculari(String kod) async {
    final taze = DateTime.now().difference(_iceOnbellekZamani) <
        const Duration(minutes: 30);
    if (_iceOnbellek != null && taze) return _iceOnbellek!;

    final sonuc = await Guvenli.dene<List<Map<String, dynamic>>?>(
      'turnAyarlari',
      () async {
        final snap = await FirebaseService.database
            .ref('${AppConstants.ayarlarPath}/turn')
            .get()
            .timeout(const Duration(seconds: 6));
        return turnAyarlariniCoz(snap.value);
      },
      varsayilan: null,
    );

    if (sonuc != null) {
      _iceOnbellek = [
        ...sonuc,
        ...AppConstants.iceServers
            .where((s) => s['urls'].toString().startsWith('stun:')),
      ];
      _iceOnbellekZamani = DateTime.now();
      return _iceOnbellek!;
    }
    return AppConstants.iceServers;
  }

  /// `ayarlar/turn` verisini WebRTC `iceServers` biçimine çevirir.
  /// Geçersiz/eksik veri için null döner.
  static List<Map<String, dynamic>>? turnAyarlariniCoz(Object? veri) {
    if (veri is! Map) return null;
    final kullanici = veri['username']?.toString() ?? '';
    final sifre = veri['credential']?.toString() ?? '';
    final ham = veri['urls'];
    final urls = <String>[
      if (ham is List) ...ham.map((e) => e.toString()),
      if (ham is Map) ...ham.values.map((e) => e.toString()),
      if (ham is String) ham,
    ].where((u) => u.startsWith('turn:') || u.startsWith('turns:')).toList();
    if (urls.isEmpty || kullanici.isEmpty || sifre.isEmpty) return null;
    return [
      {'urls': urls, 'username': kullanici, 'credential': sifre},
    ];
  }

  // ─── YAŞLI: Ekran paylaşımı ─────────────────────────────────────────────────

  /// Ekran paylaşımı başlatır. Tek bir MediaStream oluşturulur;
  /// her kod için ayrı RTCPeerConnection açılır.
  static Future<bool> ekranPaylasimBaslatCoklu({
    required List<String> eslesmeKodlari,
    String? hedefKod,
    String? sessionId,
  }) async {
    try {
      _setDurum(WebRtcDurum.baglaniyor);

      // Kalite değiştiyse mevcut stream'i yenile
      final kaliteDegisti =
          _aktifStreamKalitesi != null && _aktifStreamKalitesi != _kalite;

      // Ekran stream'inin hayatta ve aktif olup olmadığını kontrol et
      final streamAktif = !kaliteDegisti &&
          _localStream != null &&
          _localStream!.getTracks().isNotEmpty &&
          _localStream!.getVideoTracks().any((t) => t.enabled);

      if (!streamAktif) {
        // Kalite değişiminde eski stream'i kullanan bağlantılar da yenilenmeli
        if (kaliteDegisti) {
          for (final b in _baglantiler.values) {
            await b.kapat();
          }
          _baglantiler.clear();
        }
        try {
          await _localStream?.dispose();
        } catch (_) {}
        _localStream = null;

        // Android 10–15: Arka plandaysa uygulamayı öne getir ve güvenli otomatik onayı kur
        await uygulamayiOneGetir();
        await projectionOtomatikOnayKur(durationMs: 15000);

        final isHd = _kalite == VideoKalitesi.hd;
        debugPrint('🎬 Ekran yakalama başlatılıyor (getDisplayMedia, HD: $isHd)...');
        _localStream = await navigator.mediaDevices.getDisplayMedia({
          'video': {
            'width': isHd ? 720 : 480,
            'height': isHd ? 1280 : 864,
            'frameRate': isHd ? 24 : 15,
          },
          'audio': false,
        }).timeout(const Duration(seconds: 30));

        if (_localStream == null || _localStream!.getTracks().isEmpty) {
          debugPrint('⚠️ MediaProjection izni reddedildi veya stream alınamadı');
          _setDurum(WebRtcDurum.hata);
          return false;
        }
        _aktifStreamKalitesi = _kalite;
      }

      _setDurum(WebRtcDurum.ekranPaylasiliyor);

      for (final kod in eslesmeKodlari) {
        final buKodSessionId =
            (hedefKod == null || hedefKod == kod) ? sessionId : null;
        final eski = _baglantiler[kod];
        if (eski != null) {
          final state = eski.pc.connectionState;
          if (hedefKod != kod &&
              (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected ||
                  state ==
                      RTCPeerConnectionState.RTCPeerConnectionStateConnecting)) {
            continue;
          }
          _baglantiler.remove(kod);
          await eski.kapat();
        }
        await _yasliAkrabaBaglantisiOlustur(kod, sessionId: buKodSessionId);
      }

      return true;
    } catch (e, st) {
      Guvenli.logla('ekranPaylasimBaslatCoklu', e, st);
      _setDurum(WebRtcDurum.hata);
      return false;
    }
  }

  /// Belirli bir kod için yaşlı tarafında offer oluşturur ve Firebase'e yazar
  static Future<void> _yasliAkrabaBaglantisiOlustur(
    String eslesmeKodu, {
    String? sessionId,
  }) async {
    _AkrabaBaglantisi? baglanti;
    try {
      final pc = await _peerConnectionOlustur(eslesmeKodu);
      final b = _AkrabaBaglantisi(pc: pc);
      baglanti = b;
      _baglantiler[eslesmeKodu] = b;

      bool guncelMi() => identical(_baglantiler[eslesmeKodu], b) && !b.kapandi;

      pc.onConnectionState = (state) {
        debugPrint('🔗 RTCConnectionState ($eslesmeKodu): $state');
        // Kapatılmış/yerine yenisi açılmış eski bağlantının olayları yok sayılır
        if (!guncelMi()) return;
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _setDurum(WebRtcDurum.bagli);
          // Yeniden kullanılan stream hareketsiz ekranda kare üretmez; akraba siyah
          // görmesin diye birkaç kez yeniden çizim tetikle (encoder ısınana kadar).
          for (final ms in const [300, 1200, 3000]) {
            Future.delayed(Duration(milliseconds: ms), () {
              if (!guncelMi()) return;
              Guvenli.arkaPlanda(
                'ekraniTazele',
                () => _mediaProjectionChannel.invokeMethod<bool>('ekraniTazele'),
              );
            });
          }
        } else if (state ==
            RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          // Geçici dalgalanma: önce ICE restart; 10 sn sonra hâlâ kopuksa temizle
          Guvenli.arkaPlanda('restartIce', () => pc.restartIce());
          Future.delayed(const Duration(seconds: 10), () {
            if (!guncelMi()) return;
            final guncel = pc.connectionState;
            if (guncel ==
                    RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
                guncel == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
              Guvenli.arkaPlanda(
                'oturumuKapat(gecikmeli)',
                () => _yasliBaglantisiniKapat(eslesmeKodu, b),
              );
            }
          });
        } else if (state ==
            RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          debugPrint('🔌 Akraba bağlantısı koptu ($eslesmeKodu). Temizleniyor...');
          Guvenli.arkaPlanda(
            'oturumuKapat(failed)',
            () => _yasliBaglantisiniKapat(eslesmeKodu, b),
          );
        }
      };

      // Kontrol komutları kaybolmasın: güvenilir (reliable) ve sıralı kanal
      final dcInit = RTCDataChannelInit()..ordered = true;
      final dc = await pc.createDataChannel('kontrol', dcInit);
      _dataChannelDinle(dc);
      b.dataChannel = dc;

      final isHd = _kalite == VideoKalitesi.hd;
      final maxBitrateBps = isHd ? 800000 : 300000;
      final maxBitrateKbps = isHd ? 800 : 300;
      final scaleDown = isHd ? 1.5 : 3.0;

      for (final track in _localStream!.getTracks()) {
        if (track.kind == 'video') {
          await pc.addTransceiver(
            track: track,
            init: RTCRtpTransceiverInit(
              direction: TransceiverDirection.SendOnly,
              streams: [_localStream!],
              sendEncodings: [
                RTCRtpEncoding(
                  active: true,
                  maxBitrate: maxBitrateBps,
                  scaleResolutionDownBy: scaleDown,
                ),
              ],
            ),
          );
        } else {
          await pc.addTrack(track, _localStream!);
        }
      }

      final sigRef = _signalingRef(eslesmeKodu);

      // Yerel ICE adayları: offer yazılana kadar bekletilir (set() üzerine yazmasın)
      pc.onIceCandidate = (candidate) {
        if (candidate.candidate == null || b.kapandi) return;
        if (!b.offerYazildi) {
          b.bekleyenYerelAdaylar.add(candidate);
          return;
        }
        Guvenli.arkaPlanda(
          'yasli ICE yaz',
          () => sigRef
              .child(AppConstants.iceCandidatesKey)
              .push()
              .set(_adayMap(candidate, 'yasli')),
        );
      };

      final offer = await pc.createOffer({
        'offerToReceiveAudio': false,
        'offerToReceiveVideo': false,
      });
      final optimizedSdp = _sdpBitrateSindir(offer.sdp!, maxBitrateKbps);
      final offerWithBitrate = RTCSessionDescription(optimizedSdp, offer.type);
      await pc.setLocalDescription(offerWithBitrate);

      await sigRef.set({
        AppConstants.sdpOfferKey: {
          'type': offerWithBitrate.type,
          'sdp': offerWithBitrate.sdp,
        },
        if (sessionId != null && sessionId.isNotEmpty) 'sessionId': sessionId,
        'aktif': true,
        'zaman': ServerValue.timestamp,
      }).timeout(const Duration(seconds: 15));

      b.offerYazildi = true;
      for (final c in List.of(b.bekleyenYerelAdaylar)) {
        Guvenli.arkaPlanda(
          'yasli ICE yaz (bekleyen)',
          () => sigRef
              .child(AppConstants.iceCandidatesKey)
              .push()
              .set(_adayMap(c, 'yasli')),
        );
      }
      b.bekleyenYerelAdaylar.clear();

      // Akrabanın answer'ını bekle
      b.answerSub =
          sigRef.child(AppConstants.sdpAnswerKey).onValue.listen((event) async {
        try {
          final data = event.snapshot.value;
          if (data is! Map || !guncelMi()) return;
          final sdp = data['sdp'];
          final type = data['type'];
          if (sdp is! String || type is! String) return;
          if (pc.signalingState !=
              RTCSignalingState.RTCSignalingStateHaveLocalOffer) {
            return;
          }
          await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
          await b.bekleyenUzakAdaylariUygula();
          debugPrint('✅ WebRTC answer uygulandı: $eslesmeKodu');
        } catch (e) {
          Guvenli.logla('yasli answer', e);
        }
      }, onError: (Object e) => Guvenli.logla('answerSub', e));

      // Akrabanın ICE adaylarını dinle (answer'dan önce gelirse kuyruğa alınır)
      b.iceSub = sigRef
          .child(AppConstants.iceCandidatesKey)
          .onChildAdded
          .listen((event) async {
        try {
          final data = event.snapshot.value;
          if (data is! Map || data['kaynak'] == 'yasli') return;
          final aday = _adayOku(data);
          if (aday != null && guncelMi()) await b.uzakAdayEkle(aday);
        } catch (e) {
          Guvenli.logla('ICE adayı (yaşlı - $eslesmeKodu)', e);
        }
      }, onError: (Object e) => Guvenli.logla('iceSub', e));

      debugPrint('📡 Yaşlı offer oluşturuldu ve Firebase\'e yazıldı: $eslesmeKodu');
    } catch (e, st) {
      Guvenli.logla('akraba bağlantısı oluşturma ($eslesmeKodu)', e, st);
      if (baglanti != null && identical(_baglantiler[eslesmeKodu], baglanti)) {
        _baglantiler.remove(eslesmeKodu);
        await baglanti.kapat();
      }
    }
  }

  /// Yaşlı tarafında tek bir bağlantıyı (hâlâ güncelse) kapatır.
  static Future<void> _yasliBaglantisiniKapat(
    String kod,
    _AkrabaBaglantisi b,
  ) async {
    if (!identical(_baglantiler[kod], b)) return;
    _baglantiler.remove(kod);
    await b.kapat();
    await Guvenli.dene<void>(
      'signaling temizle',
      () => _signalingRef(kod).remove(),
      varsayilan: null,
      zamanAsimi: const Duration(seconds: 10),
    );
    if (_baglantiler.isEmpty) {
      _setDurum(WebRtcDurum.baglantisiz);
    }
  }

  // ─── YAŞLI: Akraba isteklerini dinle (Zero-Friction Reconnect) ──────────────

  /// Yaşlı cihazı, verilen tüm kodların `istek` düğümünü dinler.
  /// Yetkili akrabadan taze bir 'baglan' isteği gelince ekran paylaşımını başlatır.
  /// Aynı anda yalnızca bir istek işlenir; aynı oturum iki kez işlenmez.
  static Future<void> istekleriniDinlemeBaslat(List<String> eslesmeKodlari) async {
    for (final sub in _istekSublar) {
      await sub.cancel();
    }
    _istekSublar.clear();

    if (eslesmeKodlari.isEmpty) return;

    // Kalıcı Foreground Koruma Servisini başlat ("Yakınım Koruma Aktif")
    await korumaServisiBaslat();

    for (final kod in eslesmeKodlari) {
      final sub = _istekRef(kod).onValue.listen(
        (event) {
          final data = event.snapshot.value;
          if (data is Map && data['durum'] == 'baglan') {
            Guvenli.arkaPlanda(
              'istek işle',
              () => _istekIsle(kod, data, eslesmeKodlari),
            );
          }
        },
        onError: (Object e) => Guvenli.logla('istek dinleyici ($kod)', e),
      );
      _istekSublar.add(sub);
    }
  }

  static Future<void> _istekIsle(
    String kod,
    Map data,
    List<String> kodlar,
  ) async {
    final sessionId = data['sessionId']?.toString();
    if (sessionId != null && sessionId == _sonIslenenSessionId) return;

    if (_istekIsleniyor) {
      // İşlem sürerken gelen en son isteği sakla; bitince işlenir
      _bekleyenIstek = (kod: kod, data: data, kodlar: kodlar);
      return;
    }
    _istekIsleniyor = true;
    try {
      debugPrint('📩 Akraba bağlantı isteği alındı: $kod ($sessionId)');

      // Bayat istek (ör. saatler önce yazılmış) yok sayılır
      final zaman = data['zaman'];
      if (zaman is num) {
        final fark = await FirebaseService.sunucuSaatFarki();
        final simdi = DateTime.now().millisecondsSinceEpoch + fark;
        if (simdi - zaman.toInt() > _istekGecerlilikMs) {
          debugPrint('⌛ Bayat bağlantı isteği yok sayıldı: $kod');
          await _istegiTemizle(kod, sessionId);
          return;
        }
      }

      final yetkili = await FirebaseService.baglantiIstegiYetkiliMi(
        eslesmeKodu: kod,
        istekData: data,
      );
      if (!yetkili) {
        debugPrint('⛔ Yetkisiz bağlantı isteği reddedildi: $kod');
        return;
      }

      _sonIslenenSessionId = sessionId;

      final kalitePref = data['kalite']?.toString();
      if (kalitePref == 'hd') {
        _kalite = VideoKalitesi.hd;
      } else if (kalitePref == 'akici') {
        _kalite = VideoKalitesi.akici;
      }

      // İsteği hemen tüket (yalnızca bu oturuma aitse); tekrar tetiklenmesin
      await _istegiTemizle(kod, sessionId);

      await ekranPaylasimBaslatCoklu(
        eslesmeKodlari: kodlar,
        hedefKod: kod,
        sessionId: sessionId,
      );
    } finally {
      _istekIsleniyor = false;
      final bekleyen = _bekleyenIstek;
      _bekleyenIstek = null;
      if (bekleyen != null) {
        Guvenli.arkaPlanda(
          'bekleyen istek',
          () => _istekIsle(bekleyen.kod, bekleyen.data, bekleyen.kodlar),
        );
      }
    }
  }

  /// `istek` düğümünü yalnızca hâlâ aynı oturuma aitse siler (yeni isteği ezmez).
  static Future<void> _istegiTemizle(String kod, String? sessionId) async {
    await Guvenli.dene<void>(
      'istegiTemizle',
      () async {
        await _istekRef(kod).runTransaction((mevcut) {
          if (mevcut is Map &&
              sessionId != null &&
              mevcut['sessionId']?.toString() != sessionId) {
            return Transaction.abort();
          }
          return Transaction.success(null);
        });
      },
      varsayilan: null,
      zamanAsimi: const Duration(seconds: 10),
    );
  }

  /// Yaşlı "Paylaşımı Durdur" dediğinde: bağlantılar kapanır, ekran yakalama
  /// durur ve akrabanın otomatik yeniden bağlanması engellenir. Gelen yeni bir
  /// akraba isteği (akraba bilinçli olarak tekrar bağlanırsa) yine kabul edilir.
  static Future<void> paylasimiDurdur() async {
    final kodlar = _baglantiler.keys.where((k) => k != _akrabaAnahtar).toList();
    for (final b in _baglantiler.values) {
      await b.kapat();
    }
    _baglantiler.clear();
    for (final kod in kodlar) {
      await Guvenli.dene<void>(
        'kapatildi işareti',
        () => _signalingRef(kod).set({
          'kapatildi': true,
          'zaman': ServerValue.timestamp,
        }),
        varsayilan: null,
        zamanAsimi: const Duration(seconds: 10),
      );
    }
    try {
      await _localStream?.dispose();
    } catch (_) {}
    _localStream = null;
    _aktifStreamKalitesi = null;
    _setDurum(WebRtcDurum.baglantisiz);
    // Yakalama servisini koruma moduna geri al (dinleme devam eder)
    await korumaServisiBaslat();
  }

  // ─── AKRABA: İzleyici olarak bağlan ─────────────────────────────────────────

  /// Akraba cihazdan çağrılır.
  /// Firebase'den (varsa [sessionId] ile eşleşen) SDP offer okur, answer yazar, P2P bağlantı kurar.
  /// Ağ dalgalanmalarında ICE Restart + otomatik yeniden bağlanma uygular.
  static Future<bool> izleyiciOlarakBaglan({
    required String eslesmeKodu,
    String? sessionId,
    bool otomatikYenidenDeneme = false,
  }) async {
    try {
      _izleyiciOturumuAktif = true;
      if (!otomatikYenidenDeneme) {
        _autoReconnectDeneme = 0;
      }
      _reconnectGraceTimer?.cancel();
      _setDurum(WebRtcDurum.baglaniyor);
      await _akrabaTemizle();

      final pc = await _peerConnectionOlustur(eslesmeKodu);
      final baglanti = _AkrabaBaglantisi(pc: pc);
      _baglantiler[_akrabaAnahtar] = baglanti;

      bool guncelMi() =>
          identical(_baglantiler[_akrabaAnahtar], baglanti) && !baglanti.kapandi;

      pc.onConnectionState = (state) {
        debugPrint('🔗 RTCConnectionState (akraba - $eslesmeKodu): $state');
        if (!guncelMi()) return;
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _reconnectGraceTimer?.cancel();
          _autoReconnectDeneme = 0;
          _setDurum(WebRtcDurum.bagli);
        } else if (state ==
            RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          if (!_izleyiciOturumuAktif) return;
          _setDurum(WebRtcDurum.baglaniyor);
          Guvenli.arkaPlanda('restartIce', () => pc.restartIce());
          _reconnectGraceTimer?.cancel();
          _reconnectGraceTimer = Timer(const Duration(seconds: 6), () {
            if (!_izleyiciOturumuAktif || !guncelMi()) return;
            final guncel = pc.connectionState;
            if (guncel ==
                    RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
                guncel == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
              Guvenli.arkaPlanda(
                  'otomatikYenidenBaglan', () => _otomatikYenidenBaglan(eslesmeKodu));
            }
          });
        } else if (state ==
            RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          if (!_izleyiciOturumuAktif) return;
          Guvenli.arkaPlanda(
              'otomatikYenidenBaglan', () => _otomatikYenidenBaglan(eslesmeKodu));
        }
      };

      // Uzak stream gelince yayınla
      pc.onTrack = (event) {
        if (!guncelMi()) return;
        debugPrint('🎬 onTrack: streams=${event.streams.length}, track=${event.track.kind}');
        if (event.streams.isNotEmpty) {
          _uzakStream = event.streams.first;
          _uzakStreamController.add(_uzakStream);
          _setDurum(WebRtcDurum.bagli);
        } else {
          // Web uyumluluğu: stream'siz gelen track'i sarmala
          createLocalMediaStream('remote_stream').then((local) {
            local.addTrack(event.track);
            _uzakStream = local;
            _uzakStreamController.add(_uzakStream);
            _setDurum(WebRtcDurum.bagli);
          }).catchError((Object e) {
            Guvenli.logla('createLocalMediaStream', e);
          });
        }
      };

      pc.onDataChannel = (channel) {
        baglanti.dataChannel = channel;
        _dataChannelDinle(channel);
      };

      final sigRef = _signalingRef(eslesmeKodu);

      // Yerel ICE adaylarını hemen yaz (handler setLocalDescription'dan önce kurulmalı)
      pc.onIceCandidate = (candidate) {
        if (candidate.candidate == null || !guncelMi()) return;
        Guvenli.arkaPlanda(
          'akraba ICE yaz',
          () => sigRef
              .child(AppConstants.iceCandidatesKey)
              .push()
              .set(_adayMap(candidate, 'akraba')),
        );
      };

      // Yaşlı "paylaşımı durdur" derse otomatik yeniden bağlanmayı bırak
      baglanti.kapatildiSub = sigRef.child('kapatildi').onValue.listen((e) {
        if (e.snapshot.value == true && guncelMi()) {
          debugPrint('🛑 Yaşlı paylaşımı durdurdu');
          _izleyiciOturumuAktif = false;
          _reconnectGraceTimer?.cancel();
          _setDurum(WebRtcDurum.baglantisiz);
        }
      }, onError: (Object e) => Guvenli.logla('kapatildiSub', e));

      // Yaşlının geçerli offer'ını bekle (sessionId eşleşmeli)
      final completer = Completer<bool>();
      await _offerBeklemeSub?.cancel();
      _offerBeklemeSub = sigRef.onValue.listen((event) {
        final rootData = event.snapshot.value;
        if (completer.isCompleted || !guncelMi()) return;
        if (rootData is Map &&
            offerGecerliMi(rootData, beklenenSessionId: sessionId)) {
          _offerBeklemeSub?.cancel();
          _offerBeklemeSub = null;
          final offerMap = rootData[AppConstants.sdpOfferKey] as Map;
          _akrabaOfferIsle(pc, baglanti, sigRef, offerMap).then((sonuc) {
            if (!completer.isCompleted) completer.complete(sonuc);
          });
        }
      }, onError: (Object e) {
        Guvenli.logla('offer bekleme', e);
        if (!completer.isCompleted) completer.complete(false);
      });

      // Uygulama kapalıyken FCM ile uyanma + ekran izni ~20-40 sn sürebilir
      final sonuc = await completer.future.timeout(
        const Duration(seconds: 60),
        onTimeout: () {
          debugPrint('⏱️ Offer bekleme zaman aşımı (60s)');
          return false;
        },
      );
      if (!sonuc && guncelMi() && _durum != WebRtcDurum.bagli) {
        _setDurum(WebRtcDurum.baglantisiz);
      }
      return sonuc;
    } catch (e, st) {
      Guvenli.logla('izleyiciOlarakBaglan', e, st);
      _setDurum(WebRtcDurum.hata);
      return false;
    }
  }

  /// Bağlantı koptuğunda akraba tarafında artan beklemeyle otomatik kurtarma dener
  static Future<void> _otomatikYenidenBaglan(String eslesmeKodu) async {
    if (!_izleyiciOturumuAktif || _yenidenBaglanmaSuruyor) return;
    if (_autoReconnectDeneme >= _maksAutoReconnectDeneme) {
      debugPrint('⚠️ Otomatik yeniden bağlanma limiti doldu ($eslesmeKodu)');
      _setDurum(WebRtcDurum.baglantisiz);
      return;
    }
    _yenidenBaglanmaSuruyor = true;
    _autoReconnectDeneme++;
    debugPrint(
        '🔄 Otomatik yeniden bağlanma $_autoReconnectDeneme/$_maksAutoReconnectDeneme...');
    _setDurum(WebRtcDurum.baglaniyor);

    try {
      await Future.delayed(Duration(seconds: 2 * _autoReconnectDeneme));
      if (!_izleyiciOturumuAktif) return;
      final yeniSessionId = await FirebaseService.baglantiIstegiGonder(
        eslesmeKodu,
        kalite: _kalite == VideoKalitesi.hd ? 'hd' : 'akici',
      );
      if (!_izleyiciOturumuAktif) return;
      _yenidenBaglanmaSuruyor = false;
      await izleyiciOlarakBaglan(
        eslesmeKodu: eslesmeKodu,
        sessionId: yeniSessionId,
        otomatikYenidenDeneme: true,
      );
    } catch (e) {
      Guvenli.logla('otomatik yeniden bağlanma', e);
      _setDurum(WebRtcDurum.baglantisiz);
    } finally {
      _yenidenBaglanmaSuruyor = false;
    }
  }

  static Future<bool> _akrabaOfferIsle(
    RTCPeerConnection pc,
    _AkrabaBaglantisi baglanti,
    DatabaseReference sigRef,
    Map offerData,
  ) async {
    try {
      final sdp = offerData['sdp'];
      final type = offerData['type'];
      if (sdp is! String || type is! String) return false;
      await pc.setRemoteDescription(RTCSessionDescription(sdp, type));

      // Yaşlının ICE adaylarını dinle (uzak açıklama artık mevcut)
      baglanti.uzakAciklamaVar = true;
      baglanti.iceSub = sigRef
          .child(AppConstants.iceCandidatesKey)
          .onChildAdded
          .listen((event) async {
        try {
          final data = event.snapshot.value;
          if (data is! Map || data['kaynak'] == 'akraba') return;
          final aday = _adayOku(data);
          if (aday != null && !baglanti.kapandi) {
            await baglanti.uzakAdayEkle(aday);
          }
        } catch (e) {
          Guvenli.logla('ICE adayı (akraba tarafı)', e);
        }
      }, onError: (Object e) => Guvenli.logla('akraba iceSub', e));

      final answer = await pc.createAnswer({
        'offerToReceiveAudio': false,
        'offerToReceiveVideo': true,
      });

      final maxBitrateKbps = _kalite == VideoKalitesi.hd ? 800 : 300;
      final optimizedSdp = _sdpBitrateSindir(answer.sdp!, maxBitrateKbps);
      final answerWithBitrate = RTCSessionDescription(optimizedSdp, answer.type);
      await pc.setLocalDescription(answerWithBitrate);

      await sigRef.child(AppConstants.sdpAnswerKey).set({
        'type': answerWithBitrate.type,
        'sdp': answerWithBitrate.sdp,
      }).timeout(const Duration(seconds: 15));

      return true;
    } catch (e, st) {
      Guvenli.logla('akraba offer işleme', e, st);
      _setDurum(WebRtcDurum.hata);
      return false;
    }
  }

  // ─── Kontrol komutu gönder (Akraba → Yaşlı) ─────────────────────────────────

  /// Akraba tarafından çağrılır — dokunma/kaydırma/klavye komutunu data channel ile iletir.
  static Future<void> kontrolKomutuGonder(Map<String, dynamic> komut) async {
    for (final baglanti in _baglantiler.values) {
      final dc = baglanti.dataChannel;
      if (dc != null && dc.state == RTCDataChannelState.RTCDataChannelOpen) {
        try {
          await dc.send(RTCDataChannelMessage(jsonEncode(komut)));
        } catch (e) {
          Guvenli.logla('dc.send', e);
        }
        return;
      }
    }
    debugPrint('⚠️ Data channel açık değil');
  }

  // ─── Android Sistem İzinleri & Servis Yardımcıları ──────────────────────────

  static Future<bool> erisislebilirlikAktifMi() async {
    if (kIsWeb) return true;
    try {
      final result = await _remoteControlChannel
          .invokeMethod<bool>('isAccessibilityEnabled');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> erisislebilirlikAyarlariAc() async {
    if (kIsWeb) return;
    try {
      await _remoteControlChannel.invokeMethod('openAccessibilitySettings');
    } catch (_) {}
  }

  static Future<bool> overlayIzniAktifMi() async {
    if (kIsWeb) return true;
    try {
      final result = await _remoteControlChannel
          .invokeMethod<bool>('isOverlayPermissionGranted');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> overlayIzniIste() async {
    if (kIsWeb) return;
    try {
      await _remoteControlChannel.invokeMethod('requestOverlayPermission');
    } catch (_) {}
  }

  static Future<bool> pilOptimizasyonuDevreDisiMi() async {
    if (kIsWeb) return true;
    try {
      final result = await _remoteControlChannel
          .invokeMethod<bool>('isBatteryOptimizationIgnored');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> pilOptimizasyonuIzniIste() async {
    if (kIsWeb) return;
    try {
      await _remoteControlChannel
          .invokeMethod('requestIgnoreBatteryOptimization');
    } catch (_) {}
  }

  static Future<bool> korumaServisiBaslat() async {
    if (kIsWeb) return true;
    try {
      final result = await _mediaProjectionChannel
          .invokeMethod<bool>('startProtectionService');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> korumaServisiAktifMi() async {
    if (kIsWeb) return true;
    try {
      final result = await _mediaProjectionChannel
          .invokeMethod<bool>('isProtectionServiceRunning');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// MediaProjection onay penceresi açılmadan hemen önce güvenli otomatik onayı etkinleştirir
  static Future<bool> projectionOtomatikOnayKur({int durationMs = 15000}) async {
    if (kIsWeb) return true;
    try {
      final result = await _mediaProjectionChannel.invokeMethod<bool>(
        'armProjectionAutoConfirm',
        {'durationMs': durationMs},
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Yaşlı cihazı arka plandayken MediaProjection başlatılabilmesi için uygulamayı öne getirir
  static Future<bool> uygulamayiOneGetir() async {
    if (kIsWeb) return true;
    try {
      final result = await _mediaProjectionChannel
          .invokeMethod<bool>('bringToFront');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Yaşlı cihazının pil seviyesi, şarj durumu ve servis durumlarını döner
  static Future<Map<String, dynamic>> cihazDurumuAl() async {
    if (kIsWeb) {
      return {
        'batteryLevel': 100,
        'isCharging': true,
        'accessibilityEnabled': true,
        'protectionRunning': true,
      };
    }
    try {
      final res = await _remoteControlChannel
          .invokeMethod<Map<dynamic, dynamic>>('getDeviceStatus');
      if (res == null) return {};
      return Map<String, dynamic>.from(res);
    } catch (_) {
      return {};
    }
  }

  static Future<bool> yerelKomutCalistir(String commandJson) async {
    try {
      final result = await _remoteControlChannel
          .invokeMethod<bool>('executeCommand', {'command': commandJson});
      return result ?? false;
    } catch (e) {
      debugPrint('❌ Komut çalıştırma hatası: $e');
      return false;
    }
  }

  // ─── Yardımcı metotlar ────────────────────────────────────────────────────────

  static Future<RTCPeerConnection> _peerConnectionOlustur(String kod) async {
    final config = {
      'iceServers': await _iceSunuculari(kod),
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
    };
    return createPeerConnection(config);
  }

  static void _dataChannelDinle(RTCDataChannel channel) {
    channel.onMessage = (message) {
      try {
        final data = jsonDecode(message.text);
        if (data is! Map<String, dynamic>) return;
        final type = data['type']?.toString();
        if (type == 'ping') {
          // Akrabadan gelen ping'e yaşlı cihazı anında pong yanıtı döner
          final pongJson = jsonEncode({'type': 'pong', 'ts': data['ts']});
          channel
              .send(RTCDataChannelMessage(pongJson))
              .catchError((Object e) => Guvenli.logla('pong', e));
          return;
        } else if (type == 'pong') {
          final ts = data['ts'];
          if (ts is int) {
            final rtt =
                (DateTime.now().millisecondsSinceEpoch - ts).clamp(1, 9999);
            _sonPingMs = rtt;
            _pingMsController.add(rtt);
          }
          return;
        }

        _kontrolKomutController.add(data);
        if (type != null) {
          yerelKomutCalistir(message.text);
        }
      } catch (e) {
        Guvenli.logla('DataChannel mesaj', e);
      }
    };
    channel.onDataChannelState = (state) {
      debugPrint('📡 DataChannel durumu: $state');
    };
  }

  /// Hızlı yön kaydırma (`scroll`) komutu sözlüğü üretir
  static Map<String, dynamic> hizliKaydirmaKomutuOlustur({
    required double dx,
    required double dy,
    double merkezX = 0.5,
    double merkezY = 0.5,
  }) {
    return {
      'type': 'scroll',
      'x': merkezX.clamp(0.0, 1.0),
      'y': merkezY.clamp(0.0, 1.0),
      'dx': dx.clamp(-1.0, 1.0),
      'dy': dy.clamp(-1.0, 1.0),
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
  }

  /// Akraba cihazından yaşlı cihazına DataChannel üzerinden ping gönderir
  static Future<void> pingGonder() async {
    await kontrolKomutuGonder({
      'type': 'ping',
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // ─── Oturumu Kapat ────────────────────────────────────────────────────────────

  /// Akraba tarafı: izleme oturumunu kapatır (otomatik yeniden bağlanma durur).
  /// Yaşlı tarafı: [eslesmeKodu] bağlantısını kapatır; [localStreamDaDurdur]
  /// true ise ekran yakalama da durdurulur.
  static Future<void> oturumuKapat({
    String? eslesmeKodu,
    bool localStreamDaDurdur = true,
  }) async {
    _izleyiciOturumuAktif = false;
    _reconnectGraceTimer?.cancel();
    _autoReconnectDeneme = 0;

    if (eslesmeKodu != null) {
      final yerel = _baglantiler.remove(_akrabaAnahtar);
      await yerel?.kapat();
      final baglanti = _baglantiler.remove(eslesmeKodu);
      await baglanti?.kapat();

      await Guvenli.dene<void>(
        'signaling temizle',
        () => _signalingRef(eslesmeKodu).remove(),
        varsayilan: null,
        zamanAsimi: const Duration(seconds: 10),
      );

      if (_baglantiler.isEmpty || localStreamDaDurdur) {
        await _temizle();
      }
    } else {
      await _temizle();
    }
  }

  static Future<void> _akrabaTemizle() async {
    await _offerBeklemeSub?.cancel();
    _offerBeklemeSub = null;
    final yerel = _baglantiler.remove(_akrabaAnahtar);
    await yerel?.kapat();
    _uzakStream = null;
  }

  static Future<void> _temizle() async {
    _reconnectGraceTimer?.cancel();
    await _offerBeklemeSub?.cancel();
    _offerBeklemeSub = null;

    for (final baglanti in _baglantiler.values) {
      await baglanti.kapat();
    }
    _baglantiler.clear();

    _uzakStream = null;
    _setDurum(WebRtcDurum.baglantisiz);
  }

  /// Ekran paylaşımını (ve foreground servisi) tamamen sonlandırır ve kaynakları bırakır.
  /// Sadece yaşlı çıkış yaptığında çağrılmalıdır.
  static Future<void> ekranPaylasiminiTamamenDurdur() async {
    _izleyiciOturumuAktif = false;
    _aktifStreamKalitesi = null;
    for (final sub in _istekSublar) {
      await sub.cancel();
    }
    _istekSublar.clear();

    await _temizle();
    try {
      await _localStream?.dispose();
    } catch (_) {}
    _localStream = null;

    try {
      await _mediaProjectionChannel.invokeMethod('stopScreenCaptureService');
    } catch (e) {
      Guvenli.logla('stopScreenCaptureService', e);
    }
  }

  /// Eşleşme kodunu SharedPreferences'tan al
  static Future<String?> eslesmeKoduAl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(AppConstants.prefEslesmeKodu);
  }

  /// SDP içindeki video bit hızını (bitrate) sınırlandırır
  static String sdpBitrateSindir(String sdp, int bitrateKbps) {
    return _sdpBitrateSindir(sdp, bitrateKbps);
  }

  static String _sdpBitrateSindir(String sdp, int bitrateKbps) {
    final lines = sdp.split('\r\n');
    final newLines = <String>[];
    bool isVideoSection = false;

    for (var line in lines) {
      newLines.add(line);
      if (line.startsWith('m=video')) {
        isVideoSection = true;
      } else if (line.startsWith('m=')) {
        isVideoSection = false;
      }

      if (isVideoSection && line.startsWith('c=IN')) {
        newLines.add('b=AS:$bitrateKbps');
        newLines.add('b=TIAS:${bitrateKbps * 1000}');
      }
    }
    return newLines.join('\r\n');
  }
}
