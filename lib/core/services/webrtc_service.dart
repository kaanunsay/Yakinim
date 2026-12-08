import 'dart:async';
import 'dart:convert';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';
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

/// Tek bir akraba bağlantısının tutulduğu yapı
class _AkrabaBaglantisi {
  final RTCPeerConnection pc;
  RTCDataChannel? dataChannel;
  StreamSubscription? answerSub;
  StreamSubscription? iceSub;

  _AkrabaBaglantisi({required this.pc});

  Future<void> kapat() async {
    await answerSub?.cancel();
    await iceSub?.cancel();
    await dataChannel?.close();
    await pc.close();
  }
}

/// WebRTC Servisi — Yakınım Uzaktan Ekran Görüntüleme ve Kontrol
///
/// Yaşlı tarafı (Host):
///   1. [istekleriniDinlemeBaslat] → Arka planda ("Yakınım Koruma Aktif") gelen sinyali dinler
///   2. [ekranPaylasimBaslatCoklu] → Trusted pairing doğrulandıktan sonra MediaProjection ile ekranı aktarır
///   3. Her bağlanan yakın için ayrı RTCPeerConnection oluşturur ve DataChannel üzerinden jestleri uygular
///
/// Yakın tarafı (Client):
///   1. [izleyiciOlarakBaglan] → Tek tıkla (onaysız) SDP offer alır, answer yazar ve P2P oturumu başlatır
///   2. [kontrolKomutuGonder] → `tap`, `long_tap`, `swipe`, `scroll`, `key`, `text` komutlarını DataChannel ile gönderir
class WebRtcService {
  static const _remoteControlChannel = MethodChannel('yakinim/remote_control');
  static const _mediaProjectionChannel =
      MethodChannel('yakinim/media_projection');

  // Çoklu akraba: kod → bağlantı nesnesi
  static final Map<String, _AkrabaBaglantisi> _baglantiler = {};
  static MediaStream? _localStream;

  // İstek dinleyicileri (yaşlı tarafı — tüm kodlar için)
  static final List<StreamSubscription> _istekSublar = [];
  // Offer bekleme dinleyicisi (akraba tarafı)
  static StreamSubscription? _offerBeklemeSub;

  static final _durumController =
      StreamController<WebRtcDurum>.broadcast();
  static final _uzakStreamController =
      StreamController<MediaStream?>.broadcast();
  static final _kontrolKomutController =
      StreamController<Map<String, dynamic>>.broadcast();
  static final _pingMsController =
      StreamController<int?>.broadcast();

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

  // İstemci tarafı otomatik yeniden bağlanma (auto-recovery) durumu
  static bool _izleyiciOturumuAktif = false;
  static int _autoReconnectDeneme = 0;
  static const int _maksAutoReconnectDeneme = 2;
  static Timer? _reconnectGraceTimer;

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

  static void _setDurum(WebRtcDurum yeni) {
    _durum = yeni;
    _durumController.add(yeni);
  }

  // ─── YAŞLI: Ekran paylaşımını başlat (tek akraba) ──────────────────────────

  /// Yaşlı cihazdan çağrılır (tek akraba ile eski akış — geriye dönük uyumluluk).
  static Future<bool> ekranPaylasimBaslat({
    required String eslesmeKodu,
  }) async {
    return ekranPaylasimBaslatCoklu(eslesmeKodlari: [eslesmeKodu]);
  }

  // ─── YAŞLI: Çoklu akraba için ekran paylaşımı ───────────────────────────────

  /// Birden fazla akraba kodu ile ekran paylaşımı başlatır.
  /// Tek bir MediaStream oluşturulur; her akraba için ayrı RTCPeerConnection açılır.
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
      bool streamAktif = !kaliteDegisti &&
          _localStream != null &&
          _localStream!.getTracks().isNotEmpty &&
          _localStream!.getVideoTracks().any((t) => t.enabled);

      if (!streamAktif) {
        await _localStream?.dispose();
        _localStream = null;

        // Android 10–15: Arka plandaysa uygulamayı öne getir ve güvenli otomatik onayı kur
        await uygulamayiOneGetir();
        await projectionOtomatikOnayKur(durationMs: 15000);

        final isHd = _kalite == VideoKalitesi.hd;
        debugPrint('🎬 Ekran yakalama servisi başlatılıyor (getDisplayMedia, HD: $isHd)...');
        _localStream = await navigator.mediaDevices.getDisplayMedia({
          'video': {
            'width': isHd ? 720 : 480,
            'height': isHd ? 1280 : 864,
            'frameRate': isHd ? 24 : 15,
          },
          'audio': false,
        });

        if (_localStream == null || _localStream!.getTracks().isEmpty) {
          debugPrint('⚠️ MediaProjection izni reddedildi veya stream alınamadı');
          _setDurum(WebRtcDurum.hata);
          return false;
        }
        _aktifStreamKalitesi = _kalite;
      }

      _setDurum(WebRtcDurum.ekranPaylasiliyor);

      // Her akraba için bağlantı aç (yeniden bağlanan akraba varsa eski oturumu yenile)
      for (final kod in eslesmeKodlari) {
        final buKodSessionId = (hedefKod == null || hedefKod == kod) ? sessionId : null;
        if (_baglantiler.containsKey(kod)) {
          final eski = _baglantiler[kod]!;
          final state = eski.pc.connectionState;
          if (!kaliteDegisti &&
              hedefKod != kod &&
              (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected ||
                  state == RTCPeerConnectionState.RTCPeerConnectionStateConnecting)) {
            continue;
          }
          await eski.kapat();
          _baglantiler.remove(kod);
        }
        await _yasliAkrabaBaglantisiOlustur(kod, sessionId: buKodSessionId);
      }

      return true;
    } catch (e) {
      debugPrint('❌ WebRTC ekran paylaşımı başlatma hatası: $e');
      _setDurum(WebRtcDurum.hata);
      return false;
    }
  }

  /// Belirli bir akraba kodu için yaşlı tarafında offer oluşturur ve Firebase'e yazar
  static Future<void> _yasliAkrabaBaglantisiOlustur(
    String eslesmeKodu, {
    String? sessionId,
  }) async {
    try {
      final pc = await _peerConnectionOlustur();

      pc.onConnectionState = (state) {
        debugPrint('🔗 RTCConnectionState ($eslesmeKodu): $state');
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _setDurum(WebRtcDurum.bagli);
        } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          // Geçici ağ dalgalanmalarında önce ICE restart dene, 5 saniye sonra hâlâ kopuksa temizle
          try {
            pc.restartIce();
          } catch (_) {}
          Future.delayed(const Duration(seconds: 5), () {
            final guncel = _baglantiler[eslesmeKodu]?.pc.connectionState;
            if (guncel == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
                guncel == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
              oturumuKapat(eslesmeKodu: eslesmeKodu, localStreamDaDurdur: false);
            }
          });
        } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
          debugPrint('🔌 Akraba bağlantısı koptu/kapandı ($eslesmeKodu). Temizleniyor...');
          oturumuKapat(eslesmeKodu: eslesmeKodu, localStreamDaDurdur: false);
        }
      };

      // Data channel oluştur
      final dcInit = RTCDataChannelInit()
        ..ordered = true
        ..maxRetransmits = 0;
      final dc = await pc.createDataChannel('kontrol', dcInit);
      _dataChannelDinle(dc);

      final baglanti = _AkrabaBaglantisi(pc: pc)..dataChannel = dc;
      _baglantiler[eslesmeKodu] = baglanti;

      final isHd = _kalite == VideoKalitesi.hd;
      final maxBitrateBps = isHd ? 800000 : 300000;
      final maxBitrateKbps = isHd ? 800 : 300;
      final scaleDown = isHd ? 1.5 : 3.0;

      // Orijinal _localStream'in track'lerini bu bağlantıya ekle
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

      // Offer oluştur
      final offer = await pc.createOffer({
        'offerToReceiveAudio': false,
        'offerToReceiveVideo': false,
      });
      final optimizedSdp = _sdpBitrateSindir(offer.sdp!, maxBitrateKbps);
      final offerWithBitrate = RTCSessionDescription(optimizedSdp, offer.type);
      await pc.setLocalDescription(offerWithBitrate);

      final sigRef = _signalingRef(eslesmeKodu);

      // Firebase'e offer + aktif durumu + sessionId yaz
      await sigRef.set({
        AppConstants.sdpOfferKey: {
          'type': offerWithBitrate.type,
          'sdp': offerWithBitrate.sdp,
        },
        if (sessionId != null && sessionId.isNotEmpty) 'sessionId': sessionId,
        'aktif': true,
        'zaman': ServerValue.timestamp,
      });

      // ICE adaylarını Firebase'e yaz
      pc.onIceCandidate = (candidate) async {
        if (candidate.candidate == null) return;
        await sigRef.child(AppConstants.iceCandidatesKey).push().set({
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
          'kaynak': 'yasli',
        });
      };

      // Akrabanın answer'ını bekle
      baglanti.answerSub =
          sigRef.child(AppConstants.sdpAnswerKey).onValue.listen((event) async {
        final data = event.snapshot.value as Map?;
        if (data == null) return;
        if (pc.signalingState !=
            RTCSignalingState.RTCSignalingStateHaveLocalOffer) {
          return;
        }
        final answer = RTCSessionDescription(
          data['sdp'] as String,
          data['type'] as String,
        );
        await pc.setRemoteDescription(answer);
        _setDurum(WebRtcDurum.bagli);
        debugPrint('✅ WebRTC P2P bağlantısı kuruldu: $eslesmeKodu');
      });

      // Akrabanın ICE adaylarını dinle
      baglanti.iceSub =
          sigRef.child(AppConstants.iceCandidatesKey).onChildAdded.listen(
              (event) async {
        try {
          final data = event.snapshot.value as Map?;
          if (data == null) return;
          if ((data['kaynak'] as String?) == 'yasli') return;
          await pc.addCandidate(RTCIceCandidate(
            data['candidate'] as String,
            data['sdpMid'] as String?,
            data['sdpMLineIndex'] as int?,
          ));
        } catch (e) {
          debugPrint('⚠️ ICE adayı eklenirken hata (yaşlı - $eslesmeKodu): $e');
        }
      });

      debugPrint('📡 Yaşlı offer oluşturuldu ve Firebase\'e yazıldı: $eslesmeKodu');
    } catch (e) {
      debugPrint('❌ Akraba bağlantısı oluşturma hatası ($eslesmeKodu): $e');
      _baglantiler.remove(eslesmeKodu);
    }
  }

  // ─── YAŞLI: Akraba isteklerini dinle (Zero-Friction Reconnect) ──────────────

  /// Yaşlı cihazı, verilen tüm akraba kodlarını dinler.
  /// Arka plan koruma servisini ("Yakınım Koruma Aktif") başlatır ve
  /// yetkili (trusted) bir akrabadan 'baglan' isteği gelince ekran paylaşımını otomatik başlatır.
  static Future<void> istekleriniDinlemeBaslat(List<String> eslesmeKodlari) async {
    // Mevcut dinleyicileri iptal et
    for (final sub in _istekSublar) {
      await sub.cancel();
    }
    _istekSublar.clear();

    if (eslesmeKodlari.isEmpty) return;

    // Kalıcı Foreground Koruma Servisini başlat ("Yakınım Koruma Aktif")
    await korumaServisiBaslat();

    // Her kod için ayrı dinleyici
    for (final kod in eslesmeKodlari) {
      final sub = FirebaseService.database
          .ref('${AppConstants.kullanicilarPath}/$kod/${AppConstants.istekPath}')
          .onValue
          .listen((event) async {
        final data = event.snapshot.value as Map?;
        if (data != null && (data['durum'] as String?) == 'baglan') {
          debugPrint('📩 Akraba bağlantı isteği alındı: $kod');

          // Güvenlik: İsteğin eşleşmiş (trusted) bir yakından geldiğini doğrula
          final yetkili = await FirebaseService.baglantiIstegiYetkiliMi(
            eslesmeKodu: kod,
            istekData: data,
          );
          if (!yetkili) {
            debugPrint('⛔ Yetkisiz bağlantı isteği reddedildi: $kod');
            return;
          }

          // İstek içinde görüntü kalitesi tercihi varsa uygula
          final kalitePref = data['kalite']?.toString();
          if (kalitePref == 'hd') {
            _kalite = VideoKalitesi.hd;
          } else if (kalitePref == 'akici') {
            _kalite = VideoKalitesi.akici;
          }
          final sessionId = data['sessionId']?.toString();

          // Eski bağlantıyı temizleyip yeni offer oluşturabilmesi için varsa sıfırla
          final mevcut = _baglantiler.remove(kod);
          await mevcut?.kapat();

          await ekranPaylasimBaslatCoklu(
            eslesmeKodlari: eslesmeKodlari,
            hedefKod: kod,
            sessionId: sessionId,
          );
          // İsteği temizle (tekrar tetiklenmesin)
          await FirebaseService.database
              .ref('${AppConstants.kullanicilarPath}/$kod/${AppConstants.istekPath}')
              .remove();
        }
      });
      _istekSublar.add(sub);
    }
  }

  // ─── AKRABA: İzleyici olarak bağlan ─────────────────────────────────────────

  /// Akraba cihazdan çağrılır.
  /// Firebase'den (varsa [sessionId] ile eşleşen) SDP offer okur, answer yazar, P2P bağlantı kurar.
  /// Ağ dalgalanmalarında ICE Restart + otomatik yeniden bağlanma (auto-recovery) uygular.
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

      final pc = await _peerConnectionOlustur();

      // İstemci tarafı bağlantı sağlığı ve otomatik kurtarma (ICE Restart + Reconnect)
      pc.onConnectionState = (state) {
        debugPrint('🔗 RTCConnectionState (akraba - $eslesmeKodu): $state');
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _reconnectGraceTimer?.cancel();
          _autoReconnectDeneme = 0;
          _setDurum(WebRtcDurum.bagli);
        } else if (state ==
            RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          if (!_izleyiciOturumuAktif) return;
          _setDurum(WebRtcDurum.baglaniyor);
          try {
            pc.restartIce();
          } catch (_) {}
          _reconnectGraceTimer?.cancel();
          _reconnectGraceTimer = Timer(const Duration(seconds: 4), () {
            if (!_izleyiciOturumuAktif) return;
            final guncel = _baglantiler['_akraba_yerel']?.pc.connectionState;
            if (guncel ==
                    RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
                guncel == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
              _otomatikYenidenBaglan(eslesmeKodu);
            }
          });
        } else if (state ==
            RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          if (!_izleyiciOturumuAktif) return;
          _otomatikYenidenBaglan(eslesmeKodu);
        }
      };

      // Uzak stream gelince yayınla
      pc.onTrack = (event) {
        debugPrint('🎬 onTrack tetiklendi. Streams count: ${event.streams.length}, Track: ${event.track.kind}');
        if (event.streams.isNotEmpty) {
          _uzakStream = event.streams.first;
        }

        // WebRTC web uyumluluğu için track'i sarmalayalım
        if (_uzakStream == null) {
          createLocalMediaStream('remote_stream').then((local) {
            local.addTrack(event.track);
            _uzakStream = local;
            _uzakStreamController.add(_uzakStream);
            _setDurum(WebRtcDurum.bagli);
            debugPrint('✅ Uzak video stream oluşturuldu ve atandı');
          });
        } else {
          _uzakStreamController.add(_uzakStream);
          _setDurum(WebRtcDurum.bagli);
          debugPrint('✅ Uzak video stream alındı');
        }
      };

      // Tek akraba bağlantısı olarak sakla
      final baglanti = _AkrabaBaglantisi(pc: pc);
      _baglantiler['_akraba_yerel'] = baglanti;

      // Data channel'dan gelen kontrol komutlarını dinle
      pc.onDataChannel = (channel) {
        baglanti.dataChannel = channel;
        _dataChannelDinle(channel);
      };

      final sigRef = _signalingRef(eslesmeKodu);

      // Yaşlının geçerli offer'ını oku (sessionId eşleşiyorsa hemen bağlan, yoksa bekle)
      final sigSnapshot = await sigRef.get();
      final sigData = sigSnapshot.value as Map?;

      if (!offerGecerliMi(sigData, beklenenSessionId: sessionId)) {
        // Geçerli offer yok: yaşlıdan taze offer gelmesini bekle
        debugPrint('⏳ Yaşlının güncel offer\'ı bekleniyor (sessionId: $sessionId)...');
        final completer = Completer<bool>();
        await _offerBeklemeSub?.cancel();
        _offerBeklemeSub = sigRef.onValue.listen((event) async {
          final rootData = event.snapshot.value as Map?;
          if (offerGecerliMi(rootData, beklenenSessionId: sessionId) &&
              !completer.isCompleted) {
            await _offerBeklemeSub?.cancel();
            final offerMap = rootData![AppConstants.sdpOfferKey] as Map;
            final sonuc = await _akrabaOfferIsle(
                pc, baglanti, sigRef, offerMap, eslesmeKodu);
            if (!completer.isCompleted) completer.complete(sonuc);
          }
        });
        return await completer.future.timeout(
          const Duration(seconds: 30),
          onTimeout: () {
            debugPrint('⏱️ Offer bekleme zaman aşımı (30s)');
            _setDurum(WebRtcDurum.baglantisiz);
            return false;
          },
        );
      }

      // Geçerli offer var: hemen işle
      final offerData = sigData![AppConstants.sdpOfferKey] as Map;
      return await _akrabaOfferIsle(pc, baglanti, sigRef, offerData, eslesmeKodu);
    } catch (e) {
      debugPrint('❌ WebRTC izleyici bağlantı hatası: $e');
      _setDurum(WebRtcDurum.hata);
      return false;
    }
  }

  /// Bağlantı koptuğunda akraba tarafında en fazla [_maksAutoReconnectDeneme] kez otomatik kurtarma dener
  static Future<void> _otomatikYenidenBaglan(String eslesmeKodu) async {
    if (!_izleyiciOturumuAktif) return;
    if (_autoReconnectDeneme >= _maksAutoReconnectDeneme) {
      debugPrint('⚠️ Otomatik yeniden bağlanma limiti doldu ($eslesmeKodu)');
      _setDurum(WebRtcDurum.baglantisiz);
      return;
    }
    _autoReconnectDeneme++;
    debugPrint(
        '🔄 WebRTC otomatik yeniden bağlanma denemesi $_autoReconnectDeneme/$_maksAutoReconnectDeneme...');
    _setDurum(WebRtcDurum.baglaniyor);

    try {
      final yeniSessionId = await FirebaseService.baglantiIstegiGonder(
        eslesmeKodu,
        kalite: _kalite == VideoKalitesi.hd ? 'hd' : 'akici',
      );
      await izleyiciOlarakBaglan(
        eslesmeKodu: eslesmeKodu,
        sessionId: yeniSessionId,
        otomatikYenidenDeneme: true,
      );
    } catch (e) {
      debugPrint('❌ Otomatik yeniden bağlanma hatası: $e');
      _setDurum(WebRtcDurum.baglantisiz);
    }
  }

  static Future<bool> _akrabaOfferIsle(
    RTCPeerConnection pc,
    _AkrabaBaglantisi baglanti,
    DatabaseReference sigRef,
    Map offerData,
    String eslesmeKodu,
  ) async {
    try {
      final offer = RTCSessionDescription(
        offerData['sdp'] as String,
        offerData['type'] as String,
      );
      await pc.setRemoteDescription(offer);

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
      });

      // ICE adaylarını Firebase'e yaz
      pc.onIceCandidate = (candidate) async {
        if (candidate.candidate == null) return;
        await sigRef.child(AppConstants.iceCandidatesKey).push().set({
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
          'kaynak': 'akraba',
        });
      };

      // Yaşlının ICE adaylarını dinle
      baglanti.iceSub =
          sigRef.child(AppConstants.iceCandidatesKey).onChildAdded.listen(
              (event) async {
        try {
          final data = event.snapshot.value as Map?;
          if (data == null) return;
          if ((data['kaynak'] as String?) == 'akraba') return;
          await pc.addCandidate(RTCIceCandidate(
            data['candidate'] as String,
            data['sdpMid'] as String?,
            data['sdpMLineIndex'] as int?,
          ));
        } catch (e) {
          debugPrint('⚠️ ICE adayı eklenirken hata (akraba tarafı): $e');
        }
      });

      return true;
    } catch (e) {
      debugPrint('❌ Akraba offer işleme hatası: $e');
      _setDurum(WebRtcDurum.hata);
      return false;
    }
  }

  // ─── Kontrol komutu gönder (Akraba → Yaşlı) ─────────────────────────────────

  /// Akraba tarafından çağrılır — dokunma/kaydırma/klavye komutunu data channel ile iletir.
  static Future<void> kontrolKomutuGonder(
      Map<String, dynamic> komut) async {
    for (final baglanti in _baglantiler.values) {
      final dc = baglanti.dataChannel;
      if (dc != null && dc.state == RTCDataChannelState.RTCDataChannelOpen) {
        final json = jsonEncode(komut);
        try {
          await dc.send(RTCDataChannelMessage(json));
        } catch (e) {
          debugPrint('⚠️ dc.send(RTCDataChannelMessage) hatası, doğrudan String deneniyor: $e');
          try {
            await (dc as dynamic).send(json);
          } catch (e2) {
            debugPrint('❌ dc.send doğrudan String hatası: $e2');
          }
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

  static Future<RTCPeerConnection> _peerConnectionOlustur() async {
    final config = {
      'iceServers': AppConstants.iceServers,
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
    };
    final pc = await createPeerConnection(config);
    pc.onConnectionState = (state) {
      debugPrint('🔗 RTCConnectionState: $state');
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _setDurum(WebRtcDurum.bagli);
      } else if (state ==
              RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _setDurum(WebRtcDurum.baglantisiz);
      }
    };
    return pc;
  }

  static void _dataChannelDinle(RTCDataChannel channel) {
    channel.onMessage = (message) {
      try {
        final data = jsonDecode(message.text) as Map<String, dynamic>;
        final type = data['type']?.toString();
        if (type == 'ping') {
          // Akrabadan gelen ping'e yaşlı cihazı anında pong yanıtı döner
          final ts = data['ts'];
          final pongJson = jsonEncode({'type': 'pong', 'ts': ts});
          try {
            channel.send(RTCDataChannelMessage(pongJson));
          } catch (_) {}
          return;
        } else if (type == 'pong') {
          // Yaşlıdan dönen pong ile RTT gecikmesini hesapla
          final ts = data['ts'];
          if (ts is int) {
            final rtt = (DateTime.now().millisecondsSinceEpoch - ts).clamp(1, 9999);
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
        debugPrint('❌ Data channel mesaj parse hatası: $e');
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

  /// Belirli bir akrabanın bağlantısını kapatır.
  /// [localStreamDaDurdur] true ise ekran paylaşımı da tamamen durdurulur.
  static Future<void> oturumuKapat({
    String? eslesmeKodu,
    bool localStreamDaDurdur = true,
  }) async {
    _izleyiciOturumuAktif = false;
    _reconnectGraceTimer?.cancel();
    _autoReconnectDeneme = 0;

    if (eslesmeKodu != null) {
      await _signalingRef(eslesmeKodu).remove();

      final baglanti = _baglantiler.remove(eslesmeKodu);
      await baglanti?.kapat();

      final yerelBaglanti = _baglantiler.remove('_akraba_yerel');
      await yerelBaglanti?.kapat();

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
    final yerel = _baglantiler.remove('_akraba_yerel');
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
  /// Sadece yaşlı uygulamayı kapattığında veya çıkış yaptığında çağrılmalıdır.
  static Future<void> ekranPaylasiminiTamamenDurdur() async {
    _izleyiciOturumuAktif = false;
    _aktifStreamKalitesi = null;
    for (final sub in _istekSublar) {
      await sub.cancel();
    }
    _istekSublar.clear();

    await _temizle();
    await _localStream?.dispose();
    _localStream = null;

    try {
      await _mediaProjectionChannel.invokeMethod('stopScreenCaptureService');
      debugPrint('✅ Native ScreenCaptureService durduruldu.');
    } catch (e) {
      debugPrint('⚠️ Native ScreenCaptureService durdurulurken hata: $e');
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
