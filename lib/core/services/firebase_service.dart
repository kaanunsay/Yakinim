import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';
import '../models/kullanici_model.dart';
import '../utils/guvenli.dart';
import 'auth_service.dart';

class FirebaseService {
  static const _zamanAsimi = Duration(seconds: 10);

  /// Tüm servislerin tutarlı biçimde `europe-west1` RTDB örneğini kullanması için
  static FirebaseDatabase get database => FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: AppConstants.databaseURL,
      );

  static DatabaseReference get _ref => database.ref();

  static DatabaseReference _odaRef(String kod) =>
      _ref.child('${AppConstants.kullanicilarPath}/$kod');

  /// Yeni bağlantı oturumu için benzersiz sessionId üretir
  static String sessionIdUret() {
    return 'sess_${DateTime.now().millisecondsSinceEpoch}_${AuthService.kodUret()}';
  }

  /// Kayıtlı eşleşme kodları JSON string'inde [eslesmeKodu] tam eşleşiyor mu kontrol eder
  static bool eslesmeKoduKayitliMi({
    required String eslesmeKodu,
    required String? kayitliKodlarJson,
    required String? tekKod,
  }) {
    if (eslesmeKodu.isEmpty) return false;
    if (tekKod == eslesmeKodu) return true;
    if (kayitliKodlarJson == null || kayitliKodlarJson.isEmpty) return false;
    try {
      final decoded = jsonDecode(kayitliKodlarJson);
      if (decoded is List) {
        return decoded.any((e) => e.toString() == eslesmeKodu);
      }
    } catch (_) {}
    return false;
  }

  static Future<String?> _eslesmeKoduAl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(AppConstants.prefEslesmeKodu);
  }

  /// Sunucu saati ile yerel saat arasındaki fark (ms). İstek tazeliği için kullanılır.
  static Future<int> sunucuSaatFarki() async {
    return Guvenli.dene<int>(
      'sunucuSaatFarki',
      () async {
        final event = await _ref
            .child('.info/serverTimeOffset')
            .onValue
            .first
            .timeout(const Duration(seconds: 3));
        final v = event.snapshot.value;
        return v is num ? v.toInt() : 0;
      },
      varsayilan: 0,
    );
  }

  // ─── Akraba → Firebase: bağlantı isteği gönder ─────────────────────────────
  /// Akraba cihazı "Bağlan" butonuna bastığında çağrılır.
  /// Eski/bayat WebRTC sinyallerini temizler ve `aileler/$kod/istek`
  /// altına `{ durum: 'baglan', sessionId, relativeId, zaman }` yazar.
  /// Bu yazma, Cloud Function üzerinden yaşlı cihazına FCM wake-up gönderir.
  static Future<String> baglantiIstegiGonder(
    String eslesmeKodu, {
    String kalite = 'akici',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final relativeId = FirebaseAuth.instance.currentUser?.uid ??
        prefs.getString(AppConstants.prefKullaniciId) ??
        '';
    final relativeName =
        prefs.getString(AppConstants.prefKullaniciIsim) ?? 'Yakınınız';
    final sessionId = sessionIdUret();
    final oda = _odaRef(eslesmeKodu);

    // Bayat SDP offer/answer kalıntılarını temizle ki istemci eski oturuma bağlanmasın
    await Guvenli.dene<void>(
      'webrtc temizle',
      () => oda.child(AppConstants.webrtcPath).remove(),
      varsayilan: null,
      zamanAsimi: _zamanAsimi,
    );

    await oda.child(AppConstants.istekPath).set({
      'durum': 'baglan',
      'sessionId': sessionId,
      'relativeId': relativeId,
      'relativeName': relativeName,
      'kalite': kalite,
      'zaman': ServerValue.timestamp,
    }).timeout(_zamanAsimi);

    // Şeffaflık için bağlantı geçmişine kaydet (yalnızca son kayıtlar okunur)
    Guvenli.arkaPlanda(
      'gecmis',
      () => oda.child('gecmis').push().set({
        'relativeName': relativeName,
        'pairingCode': eslesmeKodu,
        'timestamp': ServerValue.timestamp,
      }),
    );

    return sessionId;
  }

  /// Bağlantı isteğini iptal et / temizle
  static Future<void> baglantiIstegiIptal(String eslesmeKodu) async {
    await Guvenli.dene<void>(
      'baglantiIstegiIptal',
      () => _odaRef(eslesmeKodu).child(AppConstants.istekPath).remove(),
      varsayilan: null,
      zamanAsimi: _zamanAsimi,
    );
  }

  /// Gelen bağlantı isteğinin bu odanın kayıtlı akrabasından geldiğini doğrular.
  /// (Database rules zaten yalnızca oda üyelerinin yazmasına izin verir; bu ek kontrol.)
  static Future<bool> baglantiIstegiYetkiliMi({
    required String eslesmeKodu,
    required Map<dynamic, dynamic> istekData,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (!eslesmeKoduKayitliMi(
      eslesmeKodu: eslesmeKodu,
      kayitliKodlarJson: prefs.getString(AppConstants.prefEslesmeKodlari),
      tekKod: prefs.getString(AppConstants.prefEslesmeKodu),
    )) {
      return false;
    }

    final relativeId = istekData['relativeId']?.toString() ?? '';
    if (relativeId.isEmpty) return false;

    return Guvenli.dene<bool>(
      'baglantiIstegiYetkiliMi',
      () async {
        final snap = await _odaRef(eslesmeKodu)
            .child('roller/akraba')
            .get()
            .timeout(_zamanAsimi);
        return snap.value?.toString() == relativeId;
      },
      varsayilan: false,
    );
  }

  // ─── Yaşlı bağlı mı kontrol (Stream) ────────────────────────────────────────
  static Stream<bool> yasliVarMiStream([String? kod]) async* {
    final eslesmeKodu = kod ?? await _eslesmeKoduAl();
    if (eslesmeKodu == null || eslesmeKodu.isEmpty) {
      yield false;
      return;
    }
    yield* _odaRef(eslesmeKodu)
        .child('roller/yasli')
        .onValue
        .map((event) => event.snapshot.exists)
        .handleError((Object e) => Guvenli.logla('yasliVarMiStream', e));
  }

  // ─── Eşleşen Yaşlı bilgisini canlı dinle ────────────────────────────────────
  static Stream<KullaniciModel?> bagliYasliModelStream([String? kod]) async* {
    final eslesmeKodu = kod ?? await _eslesmeKoduAl();
    if (eslesmeKodu == null || eslesmeKodu.isEmpty) {
      yield null;
      return;
    }
    yield* _odaRef(eslesmeKodu)
        .child('yasli')
        .onValue
        .map((event) {
          if (!event.snapshot.exists || event.snapshot.value is! Map) {
            return null;
          }
          final map = Map<String, dynamic>.from(event.snapshot.value as Map);
          return KullaniciModel.fromMap(map);
        })
        .handleError((Object e) => Guvenli.logla('bagliYasliModelStream', e));
  }

  // ─── FCM token'ı Firebase'e kaydet ──────────────────────────────────────────
  static Future<void> fcmTokenKaydet(String token, String rol) async {
    final kodlar = await AuthService.eslesmeKodlariniAl();
    for (final kod in kodlar) {
      if (kod.isEmpty) continue;
      await Guvenli.dene<void>(
        'fcmTokenKaydet($kod)',
        () => _odaRef(kod).child('$rol/${AppConstants.fcmTokenKey}').set(token),
        varsayilan: null,
        zamanAsimi: _zamanAsimi,
      );
    }
  }

  // ─── Yaşlı Cihaz Telemetrisi (Pil & Çevrimiçi Durum) ────────────────────────

  static StreamSubscription<DatabaseEvent>? _baglantiSub;
  static List<String> _varlikKodlari = const [];

  /// `.info/connected` dinlenir: Firebase bağlantısı her kurulduğunda
  /// (internet geri geldi, uygulama öne geldi) çevrimiçi durumu ve
  /// `onDisconnect` kancası otomatik yeniden kurulur.
  static void yasliVarlikTakibiBaslat(List<String> eslesmeKodlari) {
    _varlikKodlari = List.of(eslesmeKodlari);
    if (_baglantiSub != null) return;
    _baglantiSub = _ref.child('.info/connected').onValue.listen(
      (event) {
        if (event.snapshot.value != true) return;
        for (final kod in _varlikKodlari) {
          if (kod.isEmpty) continue;
          final yasliRef = _odaRef(kod).child('yasli');
          Guvenli.arkaPlanda('varlik($kod)', () async {
            await yasliRef.onDisconnect().update({
              'cevrimici': false,
              'sonGorulme': ServerValue.timestamp,
            });
            await yasliRef.update({
              'cevrimici': true,
              'sonGorulme': ServerValue.timestamp,
            });
          });
        }
      },
      onError: (Object e) => Guvenli.logla('.info/connected', e),
    );
  }

  static Future<void> yasliVarlikTakibiDurdur() async {
    await _baglantiSub?.cancel();
    _baglantiSub = null;
    for (final kod in _varlikKodlari) {
      await Guvenli.dene<void>(
        'onDisconnect.cancel($kod)',
        () => _odaRef(kod).child('yasli').onDisconnect().cancel(),
        varsayilan: null,
        zamanAsimi: _zamanAsimi,
      );
    }
    _varlikKodlari = const [];
  }

  static Future<void> yasliTelemetriGuncelle({
    required List<String> eslesmeKodlari,
    required int pilSeviyesi,
    required bool sarjOluyor,
  }) async {
    for (final kod in eslesmeKodlari) {
      if (kod.isEmpty) continue;
      await Guvenli.dene<void>(
        'telemetri($kod)',
        () => _odaRef(kod).child('yasli').update({
          'pilSeviyesi': pilSeviyesi,
          'sarjOluyor': sarjOluyor,
          'cevrimici': true,
          'sonGorulme': ServerValue.timestamp,
        }),
        varsayilan: null,
        zamanAsimi: _zamanAsimi,
      );
    }
  }

  // ─── Bağlantı Geçmişini (Audit Log) Getir ───────────────────────────────────
  static Future<List<BaglantiGecmisiModel>> baglantiGecmisiAl(
      List<String> eslesmeKodlari) async {
    final liste = <BaglantiGecmisiModel>[];
    for (final kod in eslesmeKodlari) {
      if (kod.isEmpty) continue;
      try {
        final snap = await _odaRef(kod)
            .child('gecmis')
            .limitToLast(5)
            .get()
            .timeout(_zamanAsimi);
        if (snap.exists && snap.value is Map) {
          for (final entry in (snap.value as Map).values) {
            if (entry is Map) {
              liste.add(BaglantiGecmisiModel.fromMap(entry));
            }
          }
        }
      } catch (e) {
        Guvenli.logla('baglantiGecmisiAl($kod)', e);
      }
    }
    liste.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return liste.take(5).toList();
  }
}
