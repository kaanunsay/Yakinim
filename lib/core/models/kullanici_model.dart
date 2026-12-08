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

/// Eşleşmiş Yaşlı/Yakın güven ilişkisi modeli (`pairings/{elderId}/{relativeId}`)
class TrustedPairingModel {
  final String elderId;
  final String elderName;
  final String relativeId;
  final String relativeName;
  final String pairingCode;
  final String trustedToken;
  final int createdAt;

  TrustedPairingModel({
    required this.elderId,
    required this.elderName,
    required this.relativeId,
    required this.relativeName,
    required this.pairingCode,
    required this.trustedToken,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'elderId': elderId,
      'elderName': elderName,
      'relativeId': relativeId,
      'relativeName': relativeName,
      'pairingCode': pairingCode,
      'trustedToken': trustedToken,
      'createdAt': createdAt,
      'status': 'trusted',
    };
  }

  factory TrustedPairingModel.fromMap(Map<dynamic, dynamic> map) {
    return TrustedPairingModel(
      elderId: map['elderId']?.toString() ?? '',
      elderName: map['elderName']?.toString() ?? 'Yaşlı Yakınınız',
      relativeId: map['relativeId']?.toString() ?? '',
      relativeName: map['relativeName']?.toString() ?? 'Yakınınız',
      pairingCode: map['pairingCode']?.toString() ?? '',
      trustedToken: map['trustedToken']?.toString() ?? '',
      createdAt: (map['createdAt'] is int)
          ? map['createdAt'] as int
          : DateTime.now().millisecondsSinceEpoch,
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
