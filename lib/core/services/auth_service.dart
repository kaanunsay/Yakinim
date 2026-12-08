import 'dart:convert';
import 'dart:math';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/kullanici_model.dart';
import '../constants/app_constants.dart';

class AuthService {
  static DatabaseReference get _ref => FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: AppConstants.databaseURL,
      ).ref();

  /// 6 haneli rastgele sayısal kod üret
  static String kodUret() {
    final random = Random.secure();
    return (100000 + random.nextInt(900000)).toString();
  }

  /// Kalıcı güven ilişkisi (trusted token) için kriptografik token üretir
  static String trustedTokenUret() {
    final random = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return List.generate(32, (_) => chars[random.nextInt(chars.length)]).join();
  }

  /// Akraba kaydı oluşturup Firebase'e yazar ve cihaza saklar.
  /// İsteğe bağlı olarak yaşlının ürettiği kodu girerek anında eşleşebilir.
  static Future<String> akrabaKayit(String isim, {String? yasliKodu}) async {
    final kod = (yasliKodu != null && yasliKodu.trim().length == 6)
        ? yasliKodu.trim()
        : kodUret();
    final id = 'akraba_${DateTime.now().millisecondsSinceEpoch}';
    final trustedToken = trustedTokenUret();

    final kullanici = KullaniciModel(
      id: id,
      isim: isim,
      rol: 'akraba',
      eslesmeKodu: kod,
      trustedToken: trustedToken,
    );

    try {
      debugPrint('✍️ Firebase yazılıyor: ${AppConstants.kullanicilarPath}/$kod/akraba');
      await _ref
          .child('${AppConstants.kullanicilarPath}/$kod/akraba')
          .set(kullanici.toMap());

      // Eğer yaşlı bu kod altında zaten kayıtlıysa, pairings/{elderId}/{relativeId} oluştur
      final yasliSnap = await _ref
          .child('${AppConstants.kullanicilarPath}/$kod/yasli')
          .get();
      if (yasliSnap.exists && yasliSnap.value is Map) {
        final yasliMap = Map<String, dynamic>.from(yasliSnap.value as Map);
        final elderId = yasliMap['id']?.toString() ?? 'yasli_$kod';
        final elderName = yasliMap['isim']?.toString() ?? 'Yaşlı';
        await _trustedPairingKaydet(
          elderId: elderId,
          elderName: elderName,
          relativeId: id,
          relativeName: isim,
          pairingCode: kod,
          trustedToken: trustedToken,
        );
      }

      debugPrint('✅ Firebase yazma başarılı');
    } catch (e) {
      debugPrint('❌ Firebase yazma hatası (akrabaKayit): $e');
      rethrow;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefKullaniciId, id);
    await prefs.setString(AppConstants.prefKullaniciRol, 'akraba');
    await prefs.setString(AppConstants.prefKullaniciIsim, isim);
    await prefs.setString(AppConstants.prefEslesmeKodu, kod);
    await prefs.setString(AppConstants.prefTrustedToken, trustedToken);
    await prefs.setString(
      AppConstants.prefEslesmeKodlari,
      jsonEncode([kod]),
    );

    return kod;
  }

  /// Yaşlı kaydı:
  /// - Eğer akrabaKodu verilmişse akrabanın verdiği kodu doğrular ve eşleşir.
  /// - Ayrıca yaşlı cihazı için benzersiz bir yaşlı eşleştirme kodu üretir ve
  ///   `pairings/{elderId}/{relativeId}` altında kalıcı güven ilişkisi (trustedToken) oluşturur.
  static Future<bool> yasliKayit(String isim, String akrabaKodu) async {
    final girilenKod = akrabaKodu.trim();
    final id = 'yasli_${DateTime.now().millisecondsSinceEpoch}';
    final trustedToken = trustedTokenUret();

    try {
      String aktifKod = girilenKod;
      Map<String, dynamic>? akrabaMap;

      if (girilenKod.isNotEmpty) {
        final aranacakYol = '${AppConstants.kullanicilarPath}/$girilenKod/akraba';
        debugPrint('🔍 Aranan Firebase yolu: $aranacakYol');
        final kontrol = await _ref.child(aranacakYol).get();
        if (!kontrol.exists) return false;
        if (kontrol.value is Map) {
          akrabaMap = Map<String, dynamic>.from(kontrol.value as Map);
        }
      } else {
        aktifKod = kodUret();
      }

      final kullanici = KullaniciModel(
        id: id,
        isim: isim,
        rol: 'yasli',
        eslesmeKodu: aktifKod,
        trustedToken: trustedToken,
      );

      await _ref
          .child('${AppConstants.kullanicilarPath}/$aktifKod/yasli')
          .set(kullanici.toMap());

      if (akrabaMap != null) {
        final relativeId = akrabaMap['id']?.toString() ?? 'akraba_$aktifKod';
        final relativeName = akrabaMap['isim']?.toString() ?? 'Yakınınız';
        final relativeToken =
            akrabaMap['trustedToken']?.toString() ?? trustedToken;

        await _trustedPairingKaydet(
          elderId: id,
          elderName: isim,
          relativeId: relativeId,
          relativeName: relativeName,
          pairingCode: aktifKod,
          trustedToken: relativeToken,
        );
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AppConstants.prefKullaniciId, id);
      await prefs.setString(AppConstants.prefKullaniciRol, 'yasli');
      await prefs.setString(AppConstants.prefKullaniciIsim, isim);
      await prefs.setString(AppConstants.prefEslesmeKodu, aktifKod);
      await prefs.setString(AppConstants.prefYasliKendiKodu, aktifKod);
      await prefs.setString(AppConstants.prefTrustedToken, trustedToken);
      await prefs.setString(
        AppConstants.prefEslesmeKodlari,
        jsonEncode([aktifKod]),
      );

      return true;
    } catch (e) {
      debugPrint('❌ Firebase okuma/yazma hatası: $e');
      return false;
    }
  }

  /// Yaşlı cihazında kendi benzersiz davet kodunu üretir ve beklemeye alır
  /// (PRD 2.1: Yaşlı cihazında üretilen benzersiz eşleştirme kodu ile Yakın cihazı eşleşir)
  static Future<String> yasliKendiKoduIleKayit(String isim) async {
    final kod = kodUret();
    final id = 'yasli_${DateTime.now().millisecondsSinceEpoch}';
    final trustedToken = trustedTokenUret();

    final kullanici = KullaniciModel(
      id: id,
      isim: isim,
      rol: 'yasli',
      eslesmeKodu: kod,
      trustedToken: trustedToken,
    );

    await _ref
        .child('${AppConstants.kullanicilarPath}/$kod/yasli')
        .set(kullanici.toMap());

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefKullaniciId, id);
    await prefs.setString(AppConstants.prefKullaniciRol, 'yasli');
    await prefs.setString(AppConstants.prefKullaniciIsim, isim);
    await prefs.setString(AppConstants.prefEslesmeKodu, kod);
    await prefs.setString(AppConstants.prefYasliKendiKodu, kod);
    await prefs.setString(AppConstants.prefTrustedToken, trustedToken);
    await prefs.setString(
      AppConstants.prefEslesmeKodlari,
      jsonEncode([kod]),
    );

    return kod;
  }

  /// `pairings/{elderId}/{relativeId}` altında kalıcı güven ilişkisi (trusted token) oluşturur
  static Future<void> _trustedPairingKaydet({
    required String elderId,
    required String elderName,
    required String relativeId,
    required String relativeName,
    required String pairingCode,
    required String trustedToken,
  }) async {
    final pairing = TrustedPairingModel(
      elderId: elderId,
      elderName: elderName,
      relativeId: relativeId,
      relativeName: relativeName,
      pairingCode: pairingCode,
      trustedToken: trustedToken,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );

    await _ref
        .child('${AppConstants.pairingsPath}/$elderId/$relativeId')
        .set(pairing.toMap());

    // Ayrıca kod bazlı hızlı doğrulama için kullanicilar/$pairingCode/trusted_pairings altına da yaz
    await _ref
        .child('${AppConstants.kullanicilarPath}/$pairingCode/trusted_pairings/$relativeId')
        .set(pairing.toMap());
  }

  /// Yaşlı ekranından yeni akraba kodu ekle.
  /// Firebase'de o kodun altında akraba kaydı var mı kontrol eder,
  /// varsa yaşlı bilgisini ve `pairings/{elderId}/{relativeId}` kaydını yazar.
  static Future<bool> yasliYeniAkrabaEkle(String akrabaKodu) async {
    final aranacakYol = '${AppConstants.kullanicilarPath}/$akrabaKodu/akraba';
    debugPrint('🔍 Yeni akraba kodu aranıyor: $aranacakYol');

    try {
      final kontrol = await _ref.child(aranacakYol).get();
      if (!kontrol.exists) {
        debugPrint('❌ Bu kod ile kayıtlı akraba bulunamadı');
        return false;
      }

      final prefs = await SharedPreferences.getInstance();
      final yasliId = prefs.getString(AppConstants.prefKullaniciId) ??
          'yasli_${DateTime.now().millisecondsSinceEpoch}';
      final yasliIsim = prefs.getString(AppConstants.prefKullaniciIsim) ?? 'Yaşlı';
      final trustedToken =
          prefs.getString(AppConstants.prefTrustedToken) ?? trustedTokenUret();

      final kullanici = KullaniciModel(
        id: yasliId,
        isim: yasliIsim,
        rol: 'yasli',
        eslesmeKodu: akrabaKodu,
        trustedToken: trustedToken,
      );
      await _ref
          .child('${AppConstants.kullanicilarPath}/$akrabaKodu/yasli')
          .set(kullanici.toMap());

      if (kontrol.value is Map) {
        final akrabaMap = Map<String, dynamic>.from(kontrol.value as Map);
        final relativeId = akrabaMap['id']?.toString() ?? 'akraba_$akrabaKodu';
        final relativeName = akrabaMap['isim']?.toString() ?? 'Yakınınız';
        final relativeToken =
            akrabaMap['trustedToken']?.toString() ?? trustedToken;

        await _trustedPairingKaydet(
          elderId: yasliId,
          elderName: yasliIsim,
          relativeId: relativeId,
          relativeName: relativeName,
          pairingCode: akrabaKodu,
          trustedToken: relativeToken,
        );
      }

      // Mevcut listeye yeni kodu ekle (tekrar ekleme yapma)
      final mevcut = _eslesmeKodlariListesiPrefs(prefs);
      if (!mevcut.contains(akrabaKodu)) {
        mevcut.add(akrabaKodu);
        await prefs.setString(
          AppConstants.prefEslesmeKodlari,
          jsonEncode(mevcut),
        );
      }

      debugPrint('✅ Yeni akraba başarıyla eklendi: $akrabaKodu');
      return true;
    } catch (e) {
      debugPrint('❌ Yeni akraba ekleme hatası: $e');
      return false;
    }
  }

  /// Yakın (Akraba) ekranından yaşlının ürettiği 6 haneli kodu girerek eşleşme sağlar
  static Future<bool> akrabaYasliKoduIleEsles(String yasliKodu) async {
    final kod = yasliKodu.trim();
    if (kod.length != 6) return false;

    try {
      final yasliSnap = await _ref
          .child('${AppConstants.kullanicilarPath}/$kod/yasli')
          .get();
      if (!yasliSnap.exists || yasliSnap.value is! Map) {
        return false;
      }

      final prefs = await SharedPreferences.getInstance();
      final relativeId = prefs.getString(AppConstants.prefKullaniciId) ??
          'akraba_${DateTime.now().millisecondsSinceEpoch}';
      final relativeName =
          prefs.getString(AppConstants.prefKullaniciIsim) ?? 'Yakınınız';
      final trustedToken =
          prefs.getString(AppConstants.prefTrustedToken) ?? trustedTokenUret();

      final kullanici = KullaniciModel(
        id: relativeId,
        isim: relativeName,
        rol: 'akraba',
        eslesmeKodu: kod,
        trustedToken: trustedToken,
      );

      await _ref
          .child('${AppConstants.kullanicilarPath}/$kod/akraba')
          .set(kullanici.toMap());

      final yasliMap = Map<String, dynamic>.from(yasliSnap.value as Map);
      final elderId = yasliMap['id']?.toString() ?? 'yasli_$kod';
      final elderName = yasliMap['isim']?.toString() ?? 'Yaşlı Yakınınız';

      await _trustedPairingKaydet(
        elderId: elderId,
        elderName: elderName,
        relativeId: relativeId,
        relativeName: relativeName,
        pairingCode: kod,
        trustedToken: trustedToken,
      );

      final mevcut = _eslesmeKodlariListesiPrefs(prefs);
      if (!mevcut.contains(kod)) {
        mevcut.add(kod);
      }
      await prefs.setString(
        AppConstants.prefEslesmeKodlari,
        jsonEncode(mevcut),
      );
      await prefs.setString(AppConstants.prefEslesmeKodu, kod);
      await prefs.setString(AppConstants.prefTrustedToken, trustedToken);
      return true;
    } catch (e) {
      debugPrint('❌ Akraba yaşlı kodu ile eşleşme hatası: $e');
      return false;
    }
  }

  /// Yakın (Akraba) ekranında birden fazla yaşlı varsa aktif yaşlı kodunu değiştirir
  static Future<void> aktifEslesmeKodunuSec(String kod) async {
    final prefs = await SharedPreferences.getInstance();
    final mevcut = _eslesmeKodlariListesiPrefs(prefs);
    if (!mevcut.contains(kod)) {
      mevcut.add(kod);
    }
    await prefs.setString(
      AppConstants.prefEslesmeKodlari,
      jsonEncode(mevcut),
    );
    await prefs.setString(AppConstants.prefEslesmeKodu, kod);
  }

  /// Yaşlı cihazından belirli bir akraba kodunun yetkisini kaldırır (silme)
  static Future<bool> yasliAkrabaSil(String silinecekKod) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final mevcut = _eslesmeKodlariListesiPrefs(prefs);
      if (mevcut.length <= 1) {
        // Son kalan eşleşme kodunu silmeye izin verme (cihazın en az 1 kodu kalmalı)
        return false;
      }

      mevcut.remove(silinecekKod);
      await prefs.setString(
        AppConstants.prefEslesmeKodlari,
        jsonEncode(mevcut),
      );
      if (prefs.getString(AppConstants.prefEslesmeKodu) == silinecekKod &&
          mevcut.isNotEmpty) {
        await prefs.setString(AppConstants.prefEslesmeKodu, mevcut.first);
      }

      // Firebase'deki ilgili odadan yaşlı kaydını ve trusted_pairings verisini temizle
      await _ref
          .child('${AppConstants.kullanicilarPath}/$silinecekKod/yasli')
          .remove();
      await _ref
          .child('${AppConstants.kullanicilarPath}/$silinecekKod/trusted_pairings')
          .remove();
      return true;
    } catch (e) {
      debugPrint('❌ Akraba silme hatası: $e');
      return false;
    }
  }

  /// SharedPrefs'ten tüm eşleşme kodlarını al (yaşlı için akraba kodları listesi)
  static Future<List<String>> eslesmeKodlariniAl() async {
    final prefs = await SharedPreferences.getInstance();
    return _eslesmeKodlariListesiPrefs(prefs);
  }

  static List<String> _eslesmeKodlariListesiPrefs(SharedPreferences prefs) {
    final jsonStr = prefs.getString(AppConstants.prefEslesmeKodlari);
    if (jsonStr == null || jsonStr.isEmpty) {
      final tekKod = prefs.getString(AppConstants.prefEslesmeKodu);
      return tekKod != null && tekKod.isNotEmpty ? [tekKod] : [];
    }
    try {
      final decoded = jsonDecode(jsonStr) as List<dynamic>;
      return decoded.map((e) => e.toString()).toList();
    } catch (_) {
      return [];
    }
  }

  /// Cihazda oturum açık mı kontrol et
  static Future<Map<String, String>?> girisKontrol() async {
    final prefs = await SharedPreferences.getInstance();
    final rol = prefs.getString(AppConstants.prefKullaniciRol);
    if (rol == null) return null;

    return {
      'id': prefs.getString(AppConstants.prefKullaniciId) ?? '',
      'rol': rol,
      'isim': prefs.getString(AppConstants.prefKullaniciIsim) ?? '',
      'eslesmeKodu': prefs.getString(AppConstants.prefEslesmeKodu) ?? '',
      'trustedToken': prefs.getString(AppConstants.prefTrustedToken) ?? '',
    };
  }

  /// Çıkış yap — tüm yerel veriyi temizle
  static Future<void> cikis() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  }
}
