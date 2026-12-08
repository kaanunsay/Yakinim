class AppConstants {
  static const String databaseURL =
      'https://yakinim-2d372-default-rtdb.europe-west1.firebasedatabase.app';

  // Firebase veritabanı path'leri — eşleşme kodu ve trusted pairing ile kişiye özel
  static const String kullanicilarPath = 'kullanicilar';
  static const String pairingsPath = 'pairings'; // pairings/{elderId}/{relativeId}
  static const String webrtcPath = 'webrtc'; // kullanicilar/$kod/webrtc (signaling)
  static const String istekPath = 'istek'; // kullanicilar/$kod/istek (akraba bağlantı isteği)

  // Genel anahtarlar
  static const String zamanKey = 'zaman';
  static const String fcmTokenKey = 'fcm_token';
  static const String trustedTokenKey = 'trustedToken';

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
  static const String prefTrustedToken = 'trusted_token';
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
