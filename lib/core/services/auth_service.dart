import 'dart:convert';
import 'dart:math';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/kullanici_model.dart';
import '../constants/app_constants.dart';

class AuthService {
  static final DatabaseReference _ref = FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL: AppConstants.databaseURL,
  ).ref();

  /// 6 haneli rastgele sayısal kod üret
  static String kodUret() {
    final random = Random.secure();
    return (100000 + random.nextInt(900000)).toString();
  }

  /// Akraba kaydı oluşturup Firebase'e yazar ve cihaza saklar
  static Future<String> akrabaKayit(String isim) async {
    final kod = kodUret();
    final id = 'akraba_${DateTime.now().millisecondsSinceEpoch}';

    final kullanici = KullaniciModel(
      id: id,
      isim: isim,
      rol: 'akraba',
      eslesmeKodu: kod,
    );

    try {
      debugPrint('✍️ Firebase yazılıyor: ${AppConstants.kullanicilarPath}/$kod/akraba');
      await _ref
          .child('${AppConstants.kullanicilarPath}/$kod/akraba')
          .set(kullanici.toMap());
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

    return kod;
  }

  /// Yaşlı kaydı: akrabanın verdiği kodu doğrula ve Firebase'e yaz.
  /// SharedPrefs'e prefEslesmeKodlari (JSON liste) de kaydeder.
  static Future<bool> yasliKayit(String isim, String akrabaKodu) async {
    final aranacakYol = '${AppConstants.kullanicilarPath}/$akrabaKodu/akraba';
    debugPrint('🔍 Aranan Firebase yolu: $aranacakYol');

    try {
      final kontrol = await _ref.child(aranacakYol).get();
      debugPrint('📊 snapshot.exists: ${kontrol.exists}');
      debugPrint('📊 snapshot.value: ${kontrol.value}');

      if (!kontrol.exists) return false;

      final id = 'yasli_${DateTime.now().millisecondsSinceEpoch}';

      final kullanici = KullaniciModel(
        id: id,
        isim: isim,
        rol: 'yasli',
        eslesmeKodu: akrabaKodu,
      );

      await _ref
          .child('${AppConstants.kullanicilarPath}/$akrabaKodu/yasli')
          .set(kullanici.toMap());

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AppConstants.prefKullaniciId, id);
      await prefs.setString(AppConstants.prefKullaniciRol, 'yasli');
      await prefs.setString(AppConstants.prefKullaniciIsim, isim);
      // Birincil eşleşme kodunu sakla (geriye dönük uyumluluk)
      await prefs.setString(AppConstants.prefEslesmeKodu, akrabaKodu);
      // Çoklu akraba desteği için JSON liste
      await prefs.setString(
        AppConstants.prefEslesmeKodlari,
        jsonEncode([akrabaKodu]),
      );

      return true;
    } catch (e) {
      debugPrint('❌ Firebase okuma/yazma hatası: $e');
      return false;
    }
  }

  /// Yaşlı ekranından yeni akraba kodu ekle.
  /// Firebase'de o kodun altında akraba kaydı var mı kontrol eder,
  /// varsa yaşlı bilgisini de o koda yazar ve SharedPrefs listesine ekler.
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
      final yasliId = prefs.getString(AppConstants.prefKullaniciId) ?? '';
      final yasliIsim = prefs.getString(AppConstants.prefKullaniciIsim) ?? '';

      // Yaşlı bilgisini yeni akrabanın odasına yaz
      if (yasliId.isNotEmpty) {
        final kullanici = KullaniciModel(
          id: yasliId,
          isim: yasliIsim,
          rol: 'yasli',
          eslesmeKodu: akrabaKodu,
        );
        await _ref
            .child('${AppConstants.kullanicilarPath}/$akrabaKodu/yasli')
            .set(kullanici.toMap());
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

  /// SharedPrefs'ten tüm eşleşme kodlarını al (yaşlı için akraba kodları listesi)
  static Future<List<String>> eslesmeKodlariniAl() async {
    final prefs = await SharedPreferences.getInstance();
    return _eslesmeKodlariListesiPrefs(prefs);
  }

  static List<String> _eslesmeKodlariListesiPrefs(SharedPreferences prefs) {
    final jsonStr = prefs.getString(AppConstants.prefEslesmeKodlari);
    if (jsonStr == null || jsonStr.isEmpty) {
      // Geriye dönük uyumluluk: eski tek kod varsa listeye dönüştür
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
      'rol': rol,
      'isim': prefs.getString(AppConstants.prefKullaniciIsim) ?? '',
      'eslesmeKodu': prefs.getString(AppConstants.prefEslesmeKodu) ?? '',
    };
  }

  /// Çıkış yap — tüm yerel veriyi temizle
  static Future<void> cikis() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  }
}
