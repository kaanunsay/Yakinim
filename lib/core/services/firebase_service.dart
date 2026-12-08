import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';
import '../models/kullanici_model.dart';
import 'auth_service.dart';

class FirebaseService {
  /// Tüm servislerin tutarlı biçimde `europe-west1` RTDB örneğini kullanması için
  static FirebaseDatabase get database => FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: AppConstants.databaseURL,
      );

  static DatabaseReference get _ref => database.ref();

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

  // ─── Eşleşme kodunu SharedPreferences'tan al ───────────────────────────────
  static Future<String?> _eslesmeKoduAl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(AppConstants.prefEslesmeKodu);
  }

  // ─── Akraba ismini Firebase'den çek ───────────────────────────────────────
  static Future<String> akrabaIsmiAl() async {
    final kod = await _eslesmeKoduAl();
    if (kod == null) return 'Yakınınız';

    final snapshot = await _ref
        .child('${AppConstants.kullanicilarPath}/$kod/akraba/isim')
        .get();
    return snapshot.value?.toString() ?? 'Yakınınız';
  }

  // ─── Yaşlı ismini Firebase'den çek ────────────────────────────────────────
  static Future<String> yasliIsmiAl([String? kod]) async {
    final eslesmeKodu = kod ?? await _eslesmeKoduAl();
    if (eslesmeKodu == null || eslesmeKodu.isEmpty) return 'Yakınınız';

    final snapshot = await _ref
        .child('${AppConstants.kullanicilarPath}/$eslesmeKodu/yasli/isim')
        .get();
    return snapshot.value?.toString() ?? 'Yakınınız';
  }

  // ─── Akraba → Firebase: bağlantı isteği gönder (Trusted Token ile) ─────────
  /// Akraba cihazı "Bağlan" butonuna bastığında çağrılır.
  /// Eski/bayat WebRTC sinyallerini temizler ve `kullanicilar/$eslesmeKodu/istek`
  /// altına `{ durum: 'baglan', sessionId, relativeId, trustedToken, zaman }` yazar.
  static Future<String> baglantiIstegiGonder(
    String eslesmeKodu, {
    String kalite = 'akici',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final relativeId = prefs.getString(AppConstants.prefKullaniciId) ?? '';
    final relativeName =
        prefs.getString(AppConstants.prefKullaniciIsim) ?? 'Yakınınız';
    final trustedToken = prefs.getString(AppConstants.prefTrustedToken) ?? '';
    final sessionId = sessionIdUret();

    // Bayat SDP offer/answer kalıntılarını temizle ki istemci eski oturuma bağlanmasın
    try {
      await _ref
          .child('${AppConstants.kullanicilarPath}/$eslesmeKodu/${AppConstants.webrtcPath}')
          .remove();
    } catch (_) {}

    await _ref
        .child('${AppConstants.kullanicilarPath}/$eslesmeKodu/${AppConstants.istekPath}')
        .set({
      'durum': 'baglan',
      'sessionId': sessionId,
      'relativeId': relativeId,
      'relativeName': relativeName,
      'trustedToken': trustedToken,
      'kalite': kalite,
      'zaman': ServerValue.timestamp,
    });

    // Şeffaflık için bağlantı geçmişine (audit log) kaydet
    try {
      await _ref
          .child('${AppConstants.kullanicilarPath}/$eslesmeKodu/gecmis')
          .push()
          .set({
        'relativeName': relativeName,
        'pairingCode': eslesmeKodu,
        'timestamp': ServerValue.timestamp,
      });
    } catch (_) {}

    return sessionId;
  }

  /// Bağlantı isteğini iptal et / temizle
  static Future<void> baglantiIstegiIptal(String eslesmeKodu) async {
    await _ref
        .child('${AppConstants.kullanicilarPath}/$eslesmeKodu/${AppConstants.istekPath}')
        .remove();
  }

  /// Gelen bağlantı isteğinin `pairings/{elderId}/{relativeId}` veya
  /// `kullanicilar/$eslesmeKodu` altında yetkili (trusted) olup olmadığını doğrular.
  static Future<bool> baglantiIstegiYetkiliMi({
    required String eslesmeKodu,
    required Map<dynamic, dynamic> istekData,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final kayitliKodlar = prefs.getString(AppConstants.prefEslesmeKodlari);
    final tekKod = prefs.getString(AppConstants.prefEslesmeKodu);

    // Cihazın kendi eşleştiği kodlardan biri mi? (Tam liste eşleşmesi)
    if (!eslesmeKoduKayitliMi(
      eslesmeKodu: eslesmeKodu,
      kayitliKodlarJson: kayitliKodlar,
      tekKod: tekKod,
    )) {
      return false;
    }

    final relativeId = istekData['relativeId']?.toString() ?? '';
    final gelenToken = istekData['trustedToken']?.toString() ?? '';
    final elderId = prefs.getString(AppConstants.prefKullaniciId) ?? '';

    // 1. Öncelik: pairings/{elderId}/{relativeId} doğrula
    if (elderId.isNotEmpty && relativeId.isNotEmpty) {
      final pairingSnap = await _ref
          .child('${AppConstants.pairingsPath}/$elderId/$relativeId')
          .get();
      if (pairingSnap.exists && pairingSnap.value is Map) {
        final map = pairingSnap.value as Map;
        final beklenenToken = map['trustedToken']?.toString() ?? '';
        if (beklenenToken.isNotEmpty) {
          return gelenToken.isNotEmpty && beklenenToken == gelenToken;
        }
        return true;
      }

      // 2. Öncelik: kullanicilar/$eslesmeKodu/trusted_pairings/$relativeId doğrula
      final roomPairingSnap = await _ref
          .child(
              '${AppConstants.kullanicilarPath}/$eslesmeKodu/trusted_pairings/$relativeId')
          .get();
      if (roomPairingSnap.exists && roomPairingSnap.value is Map) {
        final map = roomPairingSnap.value as Map;
        final beklenenToken = map['trustedToken']?.toString() ?? '';
        if (beklenenToken.isNotEmpty) {
          return gelenToken.isNotEmpty && beklenenToken == gelenToken;
        }
        return true;
      }
    }

    // 3. Geriye dönük uyumluluk: kullanicilar/$eslesmeKodu/akraba kaydı mevcut mu?
    final akrabaSnap = await _ref
        .child('${AppConstants.kullanicilarPath}/$eslesmeKodu/akraba')
        .get();
    if (!akrabaSnap.exists) return false;
    if (akrabaSnap.value is Map) {
      final akrabaMap = akrabaSnap.value as Map;
      final beklenenToken = akrabaMap['trustedToken']?.toString() ?? '';
      if (beklenenToken.isNotEmpty && gelenToken.isNotEmpty) {
        return beklenenToken == gelenToken;
      }
    }
    return true;
  }

  // ─── Yaşlı bağlı mı kontrol (Stream) ──────────────────────────────────────────
  static Stream<bool> yasliVarMiStream([String? kod]) async* {
    final eslesmeKodu = kod ?? await _eslesmeKoduAl();
    if (eslesmeKodu == null || eslesmeKodu.isEmpty) {
      yield false;
      return;
    }
    final ref = _ref.child('${AppConstants.kullanicilarPath}/$eslesmeKodu/yasli');
    yield* ref.onValue.map((event) {
      return event.snapshot.exists;
    });
  }

  // ─── Eşleşen Yaşlı bilgisini canlı dinle ─────────────────────────────────────
  static Stream<KullaniciModel?> bagliYasliModelStream([String? kod]) async* {
    final eslesmeKodu = kod ?? await _eslesmeKoduAl();
    if (eslesmeKodu == null || eslesmeKodu.isEmpty) {
      yield null;
      return;
    }
    final ref = _ref.child('${AppConstants.kullanicilarPath}/$eslesmeKodu/yasli');
    yield* ref.onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value is! Map) {
        return null;
      }
      final map = Map<String, dynamic>.from(event.snapshot.value as Map);
      return KullaniciModel.fromMap(map);
    });
  }

  // ─── FCM token'ı Firebase'e kaydet (tüm eşleşmiş kodlar için) ─────────────
  static Future<void> fcmTokenKaydet(String token, String rol) async {
    final kodlar = await AuthService.eslesmeKodlariniAl();
    if (kodlar.isEmpty) {
      final tek = await _eslesmeKoduAl();
      if (tek == null || tek.isEmpty) return;
      kodlar.add(tek);
    }

    for (final kod in kodlar) {
      if (kod.isEmpty) continue;
      try {
        await _ref
            .child(
                '${AppConstants.kullanicilarPath}/$kod/$rol/${AppConstants.fcmTokenKey}')
            .set(token);
      } catch (_) {}
    }
  }

  // ─── Akrabanın FCM token'ını al (bildirim göndermek için) ─────────────────
  static Future<String?> akrabaFcmTokenAl() async {
    final kod = await _eslesmeKoduAl();
    if (kod == null) return null;

    final snapshot = await _ref
        .child(
            '${AppConstants.kullanicilarPath}/$kod/akraba/${AppConstants.fcmTokenKey}')
        .get();
    return snapshot.value?.toString();
  }

  // ─── Yaşlı Cihaz Telemetrisi (Pil & Çevrimiçi Durum) ────────────────────────
  static Future<void> yasliTelemetriGuncelle({
    required List<String> eslesmeKodlari,
    required int pilSeviyesi,
    required bool sarjOluyor,
  }) async {
    for (final kod in eslesmeKodlari) {
      if (kod.isEmpty) continue;
      final yasliRef = _ref.child('${AppConstants.kullanicilarPath}/$kod/yasli');
      try {
        await yasliRef.onDisconnect().update({
          'cevrimici': false,
          'sonGorulme': ServerValue.timestamp,
        });
        await yasliRef.update({
          'pilSeviyesi': pilSeviyesi,
          'sarjOluyor': sarjOluyor,
          'cevrimici': true,
          'sonGorulme': ServerValue.timestamp,
        });
      } catch (_) {}
    }
  }

  // ─── Bağlantı Geçmişini (Audit Log) Getir ────────────────────────────────────
  static Future<List<BaglantiGecmisiModel>> baglantiGecmisiAl(
      List<String> eslesmeKodlari) async {
    final liste = <BaglantiGecmisiModel>[];
    for (final kod in eslesmeKodlari) {
      if (kod.isEmpty) continue;
      try {
        final snap = await _ref
            .child('${AppConstants.kullanicilarPath}/$kod/gecmis')
            .limitToLast(5)
            .get();
        if (snap.exists && snap.value is Map) {
          final map = snap.value as Map;
          for (final entry in map.values) {
            if (entry is Map) {
              liste.add(BaglantiGecmisiModel.fromMap(entry));
            }
          }
        }
      } catch (_) {}
    }
    liste.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return liste.take(5).toList();
  }
}
