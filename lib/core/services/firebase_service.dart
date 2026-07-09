import 'dart:async';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';

class FirebaseService {
  static final DatabaseReference _ref = FirebaseDatabase.instance.ref();

  // ─── Eşleşme kodunu SharedPreferences'tan al ───────────────────────────────
  static Future<String?> _eslesmeKoduAl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(AppConstants.prefEslesmeKodu);
  }

  // ─── Kişiye özel cagri path'i ──────────────────────────────────────────────
  static Future<DatabaseReference?> _cagriRefAl() async {
    final kod = await _eslesmeKoduAl();
    if (kod == null) return null;
    return _ref.child('${AppConstants.kullanicilarPath}/$kod/${AppConstants.cagriPath}');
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

  // ─── Çağrı durumunu anlık dinle (Stream) ──────────────────────────────────
  static Stream<bool> cagriDurumuDinle([String? kod]) async* {
    final eslesmeKodu = kod ?? await _eslesmeKoduAl();
    if (eslesmeKodu == null || eslesmeKodu.isEmpty) {
      yield false;
      return;
    }
    final ref = _ref.child(
        '${AppConstants.kullanicilarPath}/$eslesmeKodu/${AppConstants.cagriPath}');
    yield* ref.onValue.map((event) {
      final data = event.snapshot.value as Map?;
      return (data?[AppConstants.cagriDurumuKey] as bool?) ?? false;
    });
  }

  // ─── Çoklu Çağrı durumunu anlık dinle (Stream) ──────────────────────────────
  static Stream<bool> cagriDurumuDinleCoklu(List<String> kodlar) async* {
    if (kodlar.isEmpty) {
      yield false;
      return;
    }

    final streams = kodlar.map((kod) {
      return _ref
          .child('${AppConstants.kullanicilarPath}/$kod/${AppConstants.cagriPath}')
          .onValue
          .map((event) {
        final data = event.snapshot.value as Map?;
        return (data?[AppConstants.cagriDurumuKey] as bool?) ?? false;
      });
    }).toList();

    final sonDurumlar = <String, bool>{};
    final controller = StreamController<bool>.broadcast();
    final subs = <StreamSubscription>[];

    // İlk başta hepsini false olarak ayarla
    for (final kod in kodlar) {
      sonDurumlar[kod] = false;
    }

    for (int i = 0; i < kodlar.length; i++) {
      final kod = kodlar[i];
      final sub = streams[i].listen((durum) {
        sonDurumlar[kod] = durum;
        final herhangiBiriAktif = sonDurumlar.values.any((val) => val == true);
        controller.add(herhangiBiriAktif);
      }, onError: (e) {
        debugPrint('Error listening to cagri stream for $kod: $e');
      });
      subs.add(sub);
    }

    try {
      yield* controller.stream;
    } finally {
      for (final sub in subs) {
        await sub.cancel();
      }
      await controller.close();
    }
  }

  // ─── Çağrı detaylarını anlık dinle (Stream) ──────────────────────────────────
  static Stream<Map<String, dynamic>?> cagriDetayDinle([String? kod]) async* {
    final eslesmeKodu = kod ?? await _eslesmeKoduAl();
    if (eslesmeKodu == null || eslesmeKodu.isEmpty) {
      yield null;
      return;
    }
    final ref = _ref.child(
        '${AppConstants.kullanicilarPath}/$eslesmeKodu/${AppConstants.cagriPath}');
    yield* ref.onValue.map((event) {
      final data = event.snapshot.value as Map?;
      if (data == null) return null;
      return Map<String, dynamic>.from(data);
    });
  }

  // ─── Yardım çağrısı gönder (tek kod) ────────────────────────────────────────
  static Future<void> yardimCagir({String? webrtcKanal}) async {
    final cagriRef = await _cagriRefAl();
    if (cagriRef == null) return;

    await cagriRef.set({
      AppConstants.cagriDurumuKey: true,
      AppConstants.mesajKey: 'Yakınınız yardım bekliyor!',
      AppConstants.zamanKey: ServerValue.timestamp,
      AppConstants.webrtcKanalKey: webrtcKanal,
    });
  }

  // ─── Yardım çağrısı gönder (TÜM akraba kodlarına) ─────────────────────────
  /// Çoklu akraba senaryosunda tüm eşleşme kodlarına aynı anda çağrı yazar.
  static Future<void> yardimCagirTumKodlara(List<String> eslesmeKodlari) async {
    final gorevler = eslesmeKodlari.map((kod) {
      return _ref
          .child('${AppConstants.kullanicilarPath}/$kod/${AppConstants.cagriPath}')
          .set({
        AppConstants.cagriDurumuKey: true,
        AppConstants.mesajKey: 'Yakınınız yardım bekliyor!',
        AppConstants.zamanKey: ServerValue.timestamp,
        AppConstants.webrtcKanalKey: kod,
      });
    });
    await Future.wait(gorevler);
  }

  // ─── Durumu sıfırla / sorun çözüldü (tek kod) ────────────────────────────
  static Future<void> sorunCozuldu() async {
    final cagriRef = await _cagriRefAl();
    if (cagriRef == null) return;

    await cagriRef.set({
      AppConstants.cagriDurumuKey: false,
      AppConstants.mesajKey: 'Durum normal',
      AppConstants.zamanKey: ServerValue.timestamp,
    });
  }

  // ─── Durumu sıfırla / sorun çözüldü (TÜM kodlar) ─────────────────────────
  static Future<void> sorunCozulduTumKodlara(List<String> eslesmeKodlari) async {
    final gorevler = eslesmeKodlari.map((kod) {
      return _ref
          .child('${AppConstants.kullanicilarPath}/$kod/${AppConstants.cagriPath}')
          .set({
        AppConstants.cagriDurumuKey: false,
        AppConstants.mesajKey: 'Durum normal',
        AppConstants.zamanKey: ServerValue.timestamp,
      });
    });
    await Future.wait(gorevler);
  }

  // ─── Akraba → Firebase: bağlantı isteği gönder ───────────────────────────────
  /// Akraba cihazı "Uzaktan Kontrol Aç" butonuna bastığında çağrılır.
  /// kullanicilar/$eslesmeKodu/istek altına { durum: 'baglan', zaman: ... } yazar.
  static Future<void> baglantiIstegiGonder(String eslesmeKodu) async {
    await _ref
        .child('${AppConstants.kullanicilarPath}/$eslesmeKodu/${AppConstants.istekPath}')
        .set({
      'durum': 'baglan',
      'zaman': ServerValue.timestamp,
    });
  }

  /// Bağlantı isteğini iptal et / temizle
  static Future<void> baglantiIstegiIptal(String eslesmeKodu) async {
    await _ref
        .child('${AppConstants.kullanicilarPath}/$eslesmeKodu/${AppConstants.istekPath}')
        .remove();
  }

  // ─── Yaşlı → Firebase: çoklu kod dinle ───────────────────────────────────────
  /// Yaşlı cihazı, tüm akraba kodlarını döngüyle dinler.
  /// Herhangi birinden 'baglan' isteği gelince { eslesmeKodu, akrabaId } döner.
  static Stream<String?> istekDinle(List<String> eslesmeKodlari) async* {
    if (eslesmeKodlari.isEmpty) {
      yield null;
      return;
    }

    // Her kod için ayrı stream açılır; ilk gelen 'baglan' isteği döndürülür
    final streams = eslesmeKodlari.map((kod) {
      return _ref
          .child('${AppConstants.kullanicilarPath}/$kod/${AppConstants.istekPath}')
          .onValue
          .map((event) {
        final data = event.snapshot.value as Map?;
        if (data != null && (data['durum'] as String?) == 'baglan') {
          return kod;
        }
        return null;
      });
    }).toList();

    // Tüm stream'leri birleştir
    await for (final kod in _mergeStreams(streams)) {
      yield kod;
    }
  }

  /// Birden fazla Stream'i tek bir Stream'de birleştirir
  static Stream<T?> _mergeStreams<T>(List<Stream<T?>> streams) async* {
    if (streams.isEmpty) return;
    // Basit round-robin yerine broadcast controller kullan
    final controller = StreamController<T?>.broadcast();
    final subs = <StreamSubscription>[];
    for (final s in streams) {
      subs.add(s.listen(
        (val) => controller.add(val),
        onError: controller.addError,
      ));
    }
    try {
      yield* controller.stream;
    } finally {
      for (final sub in subs) {
        await sub.cancel();
      }
      await controller.close();
    }
  }

  // ─── Yaşlı bağlı mı kontrol (Future) ──────────────────────────────────────────
  static Future<bool> yasliVarMiKontrol() async {
    final prefs = await SharedPreferences.getInstance();
    final kod = prefs.getString(AppConstants.prefEslesmeKodu);
    if (kod == null) return false;

    final snapshot = await _ref
        .child('${AppConstants.kullanicilarPath}/$kod/yasli')
        .get();
    return snapshot.exists;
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

  // ─── FCM token'ı Firebase'e kaydet ────────────────────────────────────────
  static Future<void> fcmTokenKaydet(String token, String rol) async {
    final kod = await _eslesmeKoduAl();
    if (kod == null) return;

    await _ref
        .child(
            '${AppConstants.kullanicilarPath}/$kod/$rol/${AppConstants.fcmTokenKey}')
        .set(token);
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
}
