import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';
import '../models/kullanici_model.dart';
import '../utils/guvenli.dart';
import 'firebase_service.dart';

/// Açılışta kayıtlı anonim oturumun durumu.
enum OturumDurumu {
  /// Oturum yerel kayıtla eşleşiyor.
  gecerli,

  /// Auth kesin olarak oturum olmadığını ya da başka uid olduğunu söyledi.
  kayip,

  /// Zaman aşımı / hata: karar verilemedi, yerel kayıt korunur.
  belirsiz,
}

/// Eşleştirme sırasında kullanıcıya gösterilebilecek hata.
class EslesmeHatasi implements Exception {
  final String mesaj;
  const EslesmeHatasi(this.mesaj);
  @override
  String toString() => mesaj;
}

/// Sabit aile kullanımı için kimlik ve eşleştirme servisi.
///
/// Veri modeli (`aileler/{kod}`):
/// - `uyeler/{uid}`  : 'yasli' | 'akraba'  — odaya erişim yetkisi (rules bunu kontrol eder)
/// - `roller/{rol}`  : uid                  — her rolden yalnızca 1 kişi
/// - `davet`         : zaman damgası        — odaya katılım sadece son 30 dk içinde açık
/// - `yasli`, `akraba`: profil bilgileri
/// - `istek`, `webrtc`, `gecmis`: oturum verileri
///
/// Her cihaz Firebase Anonymous Auth ile kalıcı bir `uid` alır. Oda dolduktan
/// sonra kodu bilen başka biri odaya giremez.
class AuthService {
  static const _islemZamanAsimi = Duration(seconds: 15);

  static DatabaseReference get _ref => FirebaseService.database.ref();

  /// 6 haneli rastgele sayısal kod üret
  static String kodUret() {
    final random = Random.secure();
    return (100000 + random.nextInt(900000)).toString();
  }

  // ─── Firebase Anonymous Auth ────────────────────────────────────────────────

  /// Cihazın kalıcı anonim oturumunu döner; yoksa oluşturur.
  static Future<String> oturumAc() async {
    final auth = FirebaseAuth.instance;
    final mevcut = auth.currentUser;
    if (mevcut != null) return mevcut.uid;
    final sonuc =
        await auth.signInAnonymously().timeout(_islemZamanAsimi);
    final uid = sonuc.user?.uid;
    if (uid == null) throw const EslesmeHatasi('Oturum açılamadı.');
    return uid;
  }

  /// Kayıtlı anonim oturumun hâlâ geçerli olup olmadığını denetler.
  ///
  /// Yalnızca Auth kesin bir cevap verdiğinde (oturum yok / farklı uid)
  /// [OturumDurumu.kayip] döner. Zaman aşımı veya hata [OturumDurumu.belirsiz]
  /// sayılır: yavaş açılış yüzünden eşleşme kaydı asla silinmemeli.
  /// Web'de oturum IndexedDB'den asenkron yüklendiği için ilk durum beklenir.
  static Future<OturumDurumu> oturumDogrula(String kayitliUid) async {
    try {
      final auth = FirebaseAuth.instance;
      var kullanici = auth.currentUser;
      if (kullanici == null) {
        try {
          kullanici = await auth
              .authStateChanges()
              .first
              .timeout(const Duration(seconds: 8));
        } on TimeoutException {
          return OturumDurumu.belirsiz;
        }
      }
      if (kullanici == null || kullanici.uid != kayitliUid) {
        return OturumDurumu.kayip;
      }
      return OturumDurumu.gecerli;
    } catch (e) {
      Guvenli.logla('oturumDogrula', e);
      return OturumDurumu.belirsiz;
    }
  }

  // ─── Oda (aile) işlemleri ───────────────────────────────────────────────────

  static DatabaseReference _odaRef(String kod) =>
      _ref.child('${AppConstants.kullanicilarPath}/$kod');

  /// Odadaki rol → uid eşlemesini okur (oda yoksa boş map).
  static Future<Map<String, String>> _rolleriOku(String kod) async {
    final snap =
        await _odaRef(kod).child('roller').get().timeout(_islemZamanAsimi);
    if (!snap.exists || snap.value is! Map) return {};
    return (snap.value as Map)
        .map((k, v) => MapEntry(k.toString(), v.toString()));
  }

  /// Yeni oda oluşturur ve [rol] olarak ilk üye olur. Oluşan kodu döner.
  static Future<String> _odaOlustur({
    required String uid,
    required String rol,
    required String isim,
  }) async {
    for (var deneme = 0; deneme < 5; deneme++) {
      final kod = kodUret();
      final roller = await _rolleriOku(kod);
      if (roller.isNotEmpty) continue; // kod çakışması, yenisini dene
      try {
        await _odayaYaz(kod: kod, uid: uid, rol: rol, isim: isim);
        return kod;
      } catch (e) {
        Guvenli.logla('odaOlustur($kod)', e);
      }
    }
    throw const EslesmeHatasi('Kod oluşturulamadı, tekrar deneyin.');
  }

  /// Var olan odaya [rol] olarak katılır.
  static Future<void> _odayaKatil({
    required String kod,
    required String uid,
    required String rol,
    required String isim,
  }) async {
    final roller = await _rolleriOku(kod);
    if (roller.isEmpty) {
      throw const EslesmeHatasi('Kod bulunamadı. Lütfen kontrol edin.');
    }
    if (roller[rol] == uid) return; // zaten üye
    if (roller.containsKey(rol)) {
      throw const EslesmeHatasi('Bu kod zaten başka bir cihazla eşleşmiş.');
    }
    try {
      await _odayaYaz(kod: kod, uid: uid, rol: rol, isim: isim);
    } catch (e) {
      Guvenli.logla('odayaKatil($kod)', e);
      throw const EslesmeHatasi(
          'Kodun süresi dolmuş olabilir. Karşı taraf uygulamayı açıp kodu yenilesin.');
    }
  }

  /// Üyelik + rol + profil tek atomik yazma ile kaydedilir (rules bunu doğrular).
  static Future<void> _odayaYaz({
    required String kod,
    required String uid,
    required String rol,
    required String isim,
  }) async {
    final profil = KullaniciModel(
      id: uid,
      isim: isim,
      rol: rol,
      eslesmeKodu: kod,
    ).toMap();
    await _odaRef(kod).update({
      'uyeler/$uid': rol,
      'roller/$rol': uid,
      rol: profil,
      'davet': ServerValue.timestamp,
    }).timeout(_islemZamanAsimi);

    await _uyelikIndeksiniYaz(uid, kod);
  }

  /// Üyelik indeksi: kurallar bununla "bir aileye üye mi" kontrolü yapar
  /// (ayarlar/turn okuma yetkisi). Hata olursa TURN'süz devam edilir.
  static Future<void> _uyelikIndeksiniYaz(String uid, String kod) =>
      Guvenli.dene<void>(
        'uyelik indeksi',
        () => _ref.child('${AppConstants.uyelikPath}/$uid').set(kod),
        varsayilan: null,
        zamanAsimi: _islemZamanAsimi,
      );

  /// Karşı taraf henüz katılmamışsa katılım penceresini (30 dk) tazeler.
  /// Eşleşme kodu ekranda gösterildiği sürece kod geçerli kalır.
  static Future<void> davetiTazele(String kod) async {
    if (kod.isEmpty) return;
    await Guvenli.dene<void>(
      'davetiTazele',
      () => _odaRef(kod).child('davet').set(ServerValue.timestamp),
      varsayilan: null,
      zamanAsimi: _islemZamanAsimi,
    );
  }

  /// Odada iki rol de dolu değilse daveti tazeler (eşleşme bekleniyor demektir).
  static Future<void> eksikseDavetiTazele(String kod) async {
    if (kod.isEmpty) return;
    final roller = await Guvenli.dene<Map<String, String>>(
      'eksikseDavetiTazele',
      () => _rolleriOku(kod),
      varsayilan: const {'yasli': '', 'akraba': ''},
    );
    if (roller.length < 2) await davetiTazele(kod);
  }

  // ─── Yerel oturum kaydı ─────────────────────────────────────────────────────

  static Future<void> _yerelKaydet({
    required String uid,
    required String rol,
    required String isim,
    required String kod,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final mevcut = rol == 'akraba' ? _eslesmeKodlariListesiPrefs(prefs) : <String>[];
    if (!mevcut.contains(kod)) mevcut.add(kod);
    await prefs.setInt(AppConstants.prefSemaSurumu, AppConstants.semaSurumu);
    await prefs.setString(AppConstants.prefKullaniciId, uid);
    await prefs.setString(AppConstants.prefKullaniciRol, rol);
    await prefs.setString(AppConstants.prefKullaniciIsim, isim);
    await prefs.setString(AppConstants.prefEslesmeKodu, kod);
    if (rol == 'yasli') {
      await prefs.setString(AppConstants.prefYasliKendiKodu, kod);
    }
    await prefs.setString(AppConstants.prefEslesmeKodlari, jsonEncode(mevcut));
  }

  // ─── Kayıt akışları (giriş ekranı) ──────────────────────────────────────────

  /// Akraba kaydı. [yasliKodu] verilirse yaşlının odasına katılır,
  /// verilmezse yeni oda oluşturup kodunu döner.
  static Future<String> akrabaKayit(String isim, {String? yasliKodu}) async {
    final uid = await oturumAc();
    final girilen = yasliKodu?.trim() ?? '';
    String kod;
    if (girilen.length == 6) {
      await _odayaKatil(kod: girilen, uid: uid, rol: 'akraba', isim: isim);
      kod = girilen;
    } else {
      kod = await _odaOlustur(uid: uid, rol: 'akraba', isim: isim);
    }
    await _yerelKaydet(uid: uid, rol: 'akraba', isim: isim, kod: kod);
    return kod;
  }

  /// Yaşlı kaydı: akrabanın verdiği kodla odaya katılır.
  /// Kod boşsa yeni oda oluşturur. Başarısızsa false döner.
  static Future<bool> yasliKayit(String isim, String akrabaKodu) async {
    try {
      final girilen = akrabaKodu.trim();
      if (girilen.isEmpty) {
        await yasliKendiKoduIleKayit(isim);
        return true;
      }
      final uid = await oturumAc();
      await _odayaKatil(kod: girilen, uid: uid, rol: 'yasli', isim: isim);
      await _yerelKaydet(uid: uid, rol: 'yasli', isim: isim, kod: girilen);
      return true;
    } catch (e) {
      Guvenli.logla('yasliKayit', e);
      return false;
    }
  }

  /// Yaşlı cihazında yeni oda (kendi kodu) oluşturur.
  static Future<String> yasliKendiKoduIleKayit(String isim) async {
    final uid = await oturumAc();
    final kod = await _odaOlustur(uid: uid, rol: 'yasli', isim: isim);
    await _yerelKaydet(uid: uid, rol: 'yasli', isim: isim, kod: kod);
    return kod;
  }

  /// Yakın (akraba) ekranından yaşlının kodunu girerek eşleşir.
  static Future<bool> akrabaYasliKoduIleEsles(String yasliKodu) async {
    final kod = yasliKodu.trim();
    if (kod.length != 6) return false;
    try {
      final uid = await oturumAc();
      final prefs = await SharedPreferences.getInstance();
      final isim =
          prefs.getString(AppConstants.prefKullaniciIsim) ?? 'Yakınınız';
      await _odayaKatil(kod: kod, uid: uid, rol: 'akraba', isim: isim);
      await _yerelKaydet(uid: uid, rol: 'akraba', isim: isim, kod: kod);
      return true;
    } catch (e) {
      Guvenli.logla('akrabaYasliKoduIleEsles', e);
      return false;
    }
  }

  /// Yaşlı cihazı tek odada çalışır; ek akraba ekleme bu sürümde kapalıdır
  /// (arayüzde gizli). Geriye uyumluluk için false döner.
  static Future<bool> yasliYeniAkrabaEkle(String akrabaKodu) async => false;

  /// Yakın (akraba) ekranında birden fazla yaşlı varsa aktif kodu değiştirir
  static Future<void> aktifEslesmeKodunuSec(String kod) async {
    final prefs = await SharedPreferences.getInstance();
    final mevcut = _eslesmeKodlariListesiPrefs(prefs);
    if (!mevcut.contains(kod)) mevcut.add(kod);
    await prefs.setString(AppConstants.prefEslesmeKodlari, jsonEncode(mevcut));
    await prefs.setString(AppConstants.prefEslesmeKodu, kod);
  }

  /// SharedPrefs'ten tüm eşleşme kodlarını al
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

  /// Cihazda oturum açık mı kontrol et.
  ///
  /// Eski veri modelinden kalan kayıtlar veya kaybolmuş anonim oturum
  /// (ör. tarayıcı verisi silindi) durumunda yerel kayıt temizlenir ve
  /// giriş ekranı gösterilir.
  ///
  /// Firebase başlatılmış olmalıdır. Oturum doğrulanamazsa (zaman aşımı/hata)
  /// yerel kayıt korunur ve kullanıcı kendi ekranına yönlendirilir.
  static Future<Map<String, String>?> girisKontrol() async {
    final prefs = await SharedPreferences.getInstance();
    final rol = prefs.getString(AppConstants.prefKullaniciRol);
    if (rol == null) return null;

    if (prefs.getInt(AppConstants.prefSemaSurumu) != AppConstants.semaSurumu) {
      debugPrint('ℹ️ Eski eşleşme kaydı bulundu; yeniden eşleştirme gerekiyor.');
      await prefs.clear();
      return null;
    }

    final kayitliUid = prefs.getString(AppConstants.prefKullaniciId) ?? '';
    final durum = await oturumDogrula(kayitliUid);
    if (durum == OturumDurumu.kayip) {
      debugPrint('ℹ️ Anonim oturum kaybolmuş; yeniden eşleştirme gerekiyor.');
      await prefs.clear();
      return null;
    }
    if (durum == OturumDurumu.belirsiz) {
      debugPrint('ℹ️ Oturum doğrulanamadı; yerel kayıtla devam ediliyor.');
    }

    // İndeks eklenmeden önce eşleşen cihazlarda kayıt yoktur; açılışı
    // bekletmeden tamamlanır.
    final kod = prefs.getString(AppConstants.prefEslesmeKodu) ?? '';
    if (durum == OturumDurumu.gecerli && kod.isNotEmpty) {
      Guvenli.arkaPlanda(
        'uyelik indeksi tamamla',
        () => _uyelikIndeksiniYaz(kayitliUid, kod),
      );
    }

    return {
      'id': kayitliUid,
      'rol': rol,
      'isim': prefs.getString(AppConstants.prefKullaniciIsim) ?? '',
      'eslesmeKodu': prefs.getString(AppConstants.prefEslesmeKodu) ?? '',
      'trustedToken': '',
    };
  }

  /// Çıkış yap — odalardaki yerini boşaltır (yeniden eşleşebilmek için)
  /// ve tüm yerel veriyi temizler.
  static Future<void> cikis() async {
    final prefs = await SharedPreferences.getInstance();
    final rol = prefs.getString(AppConstants.prefKullaniciRol);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (rol != null && uid != null) {
      for (final kod in _eslesmeKodlariListesiPrefs(prefs)) {
        await Guvenli.dene<void>(
          'cikis($kod)',
          () => _odaRef(kod).update({
            'uyeler/$uid': null,
            'roller/$rol': null,
            rol: null,
          }),
          varsayilan: null,
          zamanAsimi: _islemZamanAsimi,
        );
      }
    }
    if (uid != null) {
      await Guvenli.dene<void>(
        'uyelik indeksi sil',
        () => _ref.child('${AppConstants.uyelikPath}/$uid').remove(),
        varsayilan: null,
        zamanAsimi: _islemZamanAsimi,
      );
    }
    await prefs.clear();
  }
}
