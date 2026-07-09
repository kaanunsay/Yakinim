import 'dart:async';
import 'dart:convert';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';

/// WebRTC bağlantı durumu
enum WebRtcDurum {
  baglantisiz,
  baglaniyor,
  bagli,
  ekranPaylasiliyor,
  hata,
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
/// Yaşlı tarafı:
///   1. [ekranPaylasimBaslat] → MediaProjection izni alır, ekranı WebRTC'ye besler
///   2. Her bağlanan akraba için ayrı RTCPeerConnection oluşturur (tek localStream)
///   3. Firebase'e SDP offer yazar (signaling); akrabanın answer'ını bekler
///
/// Akraba tarafı:
///   1. [baglantiIstegiGonderVeBekle] → Firebase'e istek yazar
///   2. Yaşlının offer'ını bekler, answer yazar, P2P bağlantı kurulur
///   3. [kontrolKomutuGonder] → JSON komut data channel ile gönderilir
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

  /// Bağlantı durumu stream'i
  static Stream<WebRtcDurum> get durumStream => _durumController.stream;

  /// Akrabanın aldığı uzak video stream'i
  static Stream<MediaStream?> get uzakStreamStream =>
      _uzakStreamController.stream;

  /// Yaşlı cihazda çalıştırılacak kontrol komutları (akrabadan gelir)
  static Stream<Map<String, dynamic>> get kontrolKomutStream =>
      _kontrolKomutController.stream;

  static WebRtcDurum _durum = WebRtcDurum.baglantisiz;
  static MediaStream? _uzakStream;

  static WebRtcDurum get durum => _durum;
  static MediaStream? get uzakStream => _uzakStream;

  // ─── Yardımcılar ────────────────────────────────────────────────────────────

  static DatabaseReference _signalingRef(String eslesmeKodu) {
    return FirebaseDatabase.instance.ref(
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
  }) async {
    try {
      _setDurum(WebRtcDurum.baglaniyor);

      // Ekran stream'inin hayatta ve aktif olup olmadığını kontrol et
      bool streamAktif = _localStream != null &&
          _localStream!.getTracks().isNotEmpty &&
          _localStream!.getVideoTracks().any((t) => t.enabled);

      if (!streamAktif) {
        await _localStream?.dispose();
        _localStream = null;

        debugPrint('🎬 Ekran yakalama servisi başlatılıyor (getDisplayMedia)...');
        _localStream = await navigator.mediaDevices.getDisplayMedia({
          'video': {
            'width': 480,
            'height': 864,
            'frameRate': 15,
          },
          'audio': false,
        });

        if (_localStream == null || _localStream!.getTracks().isEmpty) {
          debugPrint('⚠️ MediaProjection izni reddedildi veya stream alınamadı');
          _setDurum(WebRtcDurum.hata);
          return false;
        }
      }

      _setDurum(WebRtcDurum.ekranPaylasiliyor);

      // Her akraba için bağlantı aç
      for (final kod in eslesmeKodlari) {
        if (_baglantiler.containsKey(kod)) continue; // Zaten bağlı
        await _yasliAkrabaBaglantisiOlustur(kod);
      }

      return true;
    } catch (e) {
      debugPrint('❌ WebRTC ekran paylaşımı başlatma hatası: $e');
      _setDurum(WebRtcDurum.hata);
      return false;
    }
  }

  /// Belirli bir akraba kodu için yaşlı tarafında offer oluşturur ve Firebase'e yazar
  static Future<void> _yasliAkrabaBaglantisiOlustur(String eslesmeKodu) async {
    try {
      final pc = await _peerConnectionOlustur();

      pc.onConnectionState = (state) {
        debugPrint('🔗 RTCConnectionState ($eslesmeKodu): $state');
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _setDurum(WebRtcDurum.bagli);
        } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
            state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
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
                  maxBitrate: 300000,
                  scaleResolutionDownBy: 3.0,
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
      final optimizedSdp = _sdpBitrateSindir(offer.sdp!, 300);
      final offerWithBitrate = RTCSessionDescription(optimizedSdp, offer.type);
      await pc.setLocalDescription(offerWithBitrate);

      final sigRef = _signalingRef(eslesmeKodu);

      // Firebase'e offer + aktif durumu yaz
      await sigRef.set({
        AppConstants.sdpOfferKey: {
          'type': offerWithBitrate.type,
          'sdp': offerWithBitrate.sdp,
        },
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

  // ─── YAŞLI: Akraba isteklerini dinle ─────────────────────────────────────────

  /// Yaşlı cihazı, verilen tüm akraba kodlarını dinler.
  /// Herhangi birinden 'baglan' isteği gelince ekran paylaşımını otomatik başlatır.
  static Future<void> istekleriniDinlemeBaslat(List<String> eslesmeKodlari) async {
    // Mevcut dinleyicileri iptal et
    for (final sub in _istekSublar) {
      await sub.cancel();
    }
    _istekSublar.clear();

    if (eslesmeKodlari.isEmpty) return;

    // Her kod için ayrı dinleyici
    for (final kod in eslesmeKodlari) {
      final sub = FirebaseDatabase.instance
          .ref('${AppConstants.kullanicilarPath}/$kod/${AppConstants.istekPath}')
          .onValue
          .listen((event) async {
        final data = event.snapshot.value as Map?;
        if (data != null && (data['durum'] as String?) == 'baglan') {
          debugPrint('📩 Akraba bağlantı isteği alındı: $kod');
          await ekranPaylasimBaslatCoklu(eslesmeKodlari: eslesmeKodlari);
          // İsteği temizle (tekrar tetiklenmesin)
          await FirebaseDatabase.instance
              .ref('${AppConstants.kullanicilarPath}/$kod/${AppConstants.istekPath}')
              .remove();
        }
      });
      _istekSublar.add(sub);
    }
  }

  // ─── AKRABA: İzleyici olarak bağlan ─────────────────────────────────────────

  /// Akraba cihazdan çağrılır.
  /// Firebase'den SDP offer okur, answer yazar, P2P bağlantı kurar.
  static Future<bool> izleyiciOlarakBaglan({
    required String eslesmeKodu,
  }) async {
    try {
      _setDurum(WebRtcDurum.baglaniyor);
      await _akrabaTemizle();

      final pc = await _peerConnectionOlustur();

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

      // Yaşlının offer'ını oku (zaten varsa hemen bağlan, yoksa bekle)
      final offerSnapshot =
          await sigRef.child(AppConstants.sdpOfferKey).get();
      final offerData = offerSnapshot.value as Map?;

      if (offerData == null) {
        // Offer yok: yaşlıdan offer gelmesini bekle
        debugPrint('⏳ Yaşlının offer\'ı bekleniyor...');
        final completer = Completer<bool>();
        await _offerBeklemeSub?.cancel();
        _offerBeklemeSub =
            sigRef.child(AppConstants.sdpOfferKey).onValue.listen((event) async {
          final data = event.snapshot.value as Map?;
          if (data != null && !completer.isCompleted) {
            await _offerBeklemeSub?.cancel();
            final sonuc = await _akrabaOfferIsle(pc, baglanti, sigRef, data, eslesmeKodu);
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

      // Offer var: hemen işle
      return await _akrabaOfferIsle(pc, baglanti, sigRef, offerData, eslesmeKodu);
    } catch (e) {
      debugPrint('❌ WebRTC izleyici bağlantı hatası: $e');
      _setDurum(WebRtcDurum.hata);
      return false;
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

      final optimizedSdp = _sdpBitrateSindir(answer.sdp!, 300);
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

  /// Akraba tarafından çağrılır — dokunma komutunu data channel ile iletir.
  static Future<void> kontrolKomutuGonder(
      Map<String, dynamic> komut) async {
    // Mevcut bağlantılardaki ilk açık data channel'ı bul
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

  // ─── Accessibility Service yardımcıları ──────────────────────────────────────

  static Future<bool> erisislebilirlikAktifMi() async {
    try {
      final result = await _remoteControlChannel
          .invokeMethod<bool>('isAccessibilityEnabled');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> erisislebilirlikAyarlariAc() async {
    try {
      await _remoteControlChannel.invokeMethod('openAccessibilitySettings');
    } catch (_) {}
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
        _kontrolKomutController.add(data);
        if (data.containsKey('type')) {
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

  // ─── Oturumu Kapat ────────────────────────────────────────────────────────────

  /// Belirli bir akrabanın bağlantısını kapatır.
  /// [localStreamDaDurdur] true ise ekran paylaşımı da tamamen durdurulur.
  static Future<void> oturumuKapat({
    String? eslesmeKodu,
    bool localStreamDaDurdur = true,
  }) async {
    if (eslesmeKodu != null) {
      // Firebase signaling verisini temizle
      await _signalingRef(eslesmeKodu).remove();
      
      // İlgili akraba bağlantısını kapat
      final baglanti = _baglantiler.remove(eslesmeKodu);
      await baglanti?.kapat();

      // Akraba cihazı ise '_akraba_yerel' anahtarlı bağlantıyı da kapat
      final yerelBaglanti = _baglantiler.remove('_akraba_yerel');
      await yerelBaglanti?.kapat();

      // Eğer başka bağlantı yoksa veya localStream durdurulmak isteniyorsa temizle
      if (_baglantiler.isEmpty || localStreamDaDurdur) {
        await _temizle();
      }
    } else {
      // Tüm bağlantıları kapat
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

