import 'dart:async';

import 'package:flutter/foundation.dart';

/// Uygulama genelinde sessiz hata loglama ve güvenli çalıştırma yardımcıları.
///
/// Amaç: Hiçbir senaryoda uygulamanın çökmemesi; hatalar loglanır ve
/// çağıran taraf güvenli bir varsayılan değerle devam eder.
class Guvenli {
  Guvenli._();

  /// Hatayı sessizce loglar (release'de de logcat / tarayıcı konsoluna düşer).
  static void logla(String yer, Object hata, [StackTrace? stack]) {
    debugPrint('⚠️ [$yer] $hata');
    if (stack != null && kDebugMode) {
      debugPrint(stack.toString());
    }
  }

  /// [islem]'i çalıştırır; hata veya zaman aşımında [varsayilan] döner.
  static Future<T> dene<T>(
    String yer,
    Future<T> Function() islem, {
    required T varsayilan,
    Duration? zamanAsimi,
  }) async {
    try {
      final f = islem();
      return zamanAsimi == null ? await f : await f.timeout(zamanAsimi);
    } catch (e, st) {
      logla(yer, e, st);
      return varsayilan;
    }
  }

  /// Sonucu önemsiz olan işlemleri (fire-and-forget) güvenle başlatır.
  static void arkaPlanda(String yer, Future<void> Function() islem) {
    unawaited(dene<void>(yer, islem, varsayilan: null));
  }
}

/// Aynı işlemin üst üste (double-tap / spam click) çalışmasını engelleyen kilit.
///
/// - İşlem sürerken gelen çağrılar yok sayılır.
/// - İşlem bittikten sonra [bekleme] süresi dolmadan gelen çağrılar da yok sayılır.
class IslemKilidi {
  IslemKilidi({this.bekleme = const Duration(milliseconds: 600)});

  final Duration bekleme;
  bool _mesgul = false;
  DateTime _sonBitis = DateTime.fromMillisecondsSinceEpoch(0);

  bool get mesgul => _mesgul;

  /// İşlem çalıştıysa true, kilit yüzünden atlandıysa false döner.
  Future<bool> calistir(Future<void> Function() islem) async {
    if (_mesgul) return false;
    if (DateTime.now().difference(_sonBitis) < bekleme) return false;
    _mesgul = true;
    try {
      await islem();
      return true;
    } finally {
      _mesgul = false;
      _sonBitis = DateTime.now();
    }
  }
}
