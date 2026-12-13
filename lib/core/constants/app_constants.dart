class AppConstants {
  static const String databaseURL =
      'https://yakinim-2d372-default-rtdb.europe-west1.firebasedatabase.app';

  // Firebase veritabanı path'leri — her aile tek bir odada: aileler/{6 haneli kod}
  static const String kullanicilarPath = 'aileler';
  static const String webrtcPath = 'webrtc'; // aileler/$kod/webrtc (signaling)
  static const String ayarlarPath = 'ayarlar'; // ayarlar/turn (yalnızca aile üyeleri okur)
  static const String uyelikPath = 'uyelikler'; // uyelikler/{uid} = kod
  static const String istekPath = 'istek'; // aileler/$kod/istek (akraba bağlantı isteği)

  /// Yerel kayıt şeması. Değişirse eski kayıtlar temizlenip yeniden eşleştirme istenir.
  static const int semaSurumu = 2;

  // Genel anahtarlar
  static const String zamanKey = 'zaman';

  // WebRTC sinyal anahtarları
  static const String sdpOfferKey = 'offer';
  static const String sdpAnswerKey = 'answer';
  static const String iceCandidatesKey = 'ice_candidates';

  static const String appAdi = 'Yakınım';

  // SharedPreferences anahtarları
  static const String prefKullaniciId = 'kullanici_id';
  static const String prefKullaniciRol = 'kullanici_rol';
  static const String prefKullaniciIsim = 'kullanici_isim';
  static const String prefEslesmeKodu = 'eslesme_kodu';
  static const String prefSemaSurumu = 'sema_surumu';
  /// Yaşlı cihazında kendi benzersiz kodu (Yakınların yaşlı kodunu girerek eşleşebilmesi için)
  static const String prefYasliKendiKodu = 'yasli_kendi_kodu';
  /// Yaşlı cihazında tüm akraba kodlarının JSON listesi: '["123456","789012"]'
  static const String prefEslesmeKodlari = 'eslesme_kodlari';

  static const List<Map<String, dynamic>> iceServers = [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
    {'urls': 'stun:stun2.l.google.com:19302'},
    // Farklı ağlar için ücretsiz TURN (Metered.ca open relay)
    {
      'urls': 'turn:openrelay.metered.ca:80?transport=udp',
      'username': 'openrelayproject',
      'credential': 'openrelayproject',
    },
    {
      'urls': 'turn:openrelay.metered.ca:80?transport=tcp',
      'username': 'openrelayproject',
      'credential': 'openrelayproject',
    },
    {
      'urls': 'turn:openrelay.metered.ca:443?transport=udp',
      'username': 'openrelayproject',
      'credential': 'openrelayproject',
    },
    {
      'urls': 'turn:openrelay.metered.ca:443?transport=tcp',
      'username': 'openrelayproject',
      'credential': 'openrelayproject',
    },
  ];
}
