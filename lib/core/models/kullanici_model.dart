class KullaniciModel {
  final String id;
  final String isim;
  final String rol; // 'yasli' veya 'akraba'
  final String eslesmeKodu;
  final String? trustedToken;
  final int? pilSeviyesi;
  final bool? sarjOluyor;
  final bool? cevrimici;
  final int? sonGorulme;

  KullaniciModel({
    required this.id,
    required this.isim,
    required this.rol,
    required this.eslesmeKodu,
    this.trustedToken,
    this.pilSeviyesi,
    this.sarjOluyor,
    this.cevrimici,
    this.sonGorulme,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'isim': isim,
      'rol': rol,
      'eslesmeKodu': eslesmeKodu,
      if (trustedToken != null) 'trustedToken': trustedToken,
      if (pilSeviyesi != null) 'pilSeviyesi': pilSeviyesi,
      if (sarjOluyor != null) 'sarjOluyor': sarjOluyor,
      if (cevrimici != null) 'cevrimici': cevrimici,
      if (sonGorulme != null) 'sonGorulme': sonGorulme,
    };
  }

  factory KullaniciModel.fromMap(Map<String, dynamic> map) {
    return KullaniciModel(
      id: map['id']?.toString() ?? '',
      isim: map['isim']?.toString() ?? '',
      rol: map['rol']?.toString() ?? '',
      eslesmeKodu: map['eslesmeKodu']?.toString() ?? '',
      trustedToken: map['trustedToken']?.toString(),
      pilSeviyesi: (map['pilSeviyesi'] is num)
          ? (map['pilSeviyesi'] as num).toInt()
          : null,
      sarjOluyor: map['sarjOluyor'] == true,
      cevrimici: map['cevrimici'] == true,
      sonGorulme: (map['sonGorulme'] is num)
          ? (map['sonGorulme'] as num).toInt()
          : null,
    );
  }
}

/// Uzaktan destek bağlantı geçmişi (Audit Log) modeli
class BaglantiGecmisiModel {
  final String relativeName;
  final String pairingCode;
  final int timestamp;

  BaglantiGecmisiModel({
    required this.relativeName,
    required this.pairingCode,
    required this.timestamp,
  });

  Map<String, dynamic> toMap() {
    return {
      'relativeName': relativeName,
      'pairingCode': pairingCode,
      'timestamp': timestamp,
    };
  }

  factory BaglantiGecmisiModel.fromMap(Map<dynamic, dynamic> map) {
    return BaglantiGecmisiModel(
      relativeName: map['relativeName']?.toString() ?? 'Yakınınız',
      pairingCode: map['pairingCode']?.toString() ?? '',
      timestamp: (map['timestamp'] is num)
          ? (map['timestamp'] as num).toInt()
          : DateTime.now().millisecondsSinceEpoch,
    );
  }
}
