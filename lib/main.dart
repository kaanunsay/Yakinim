import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/services/auth_service.dart';
import 'core/services/notification_service.dart';
import 'core/utils/guvenli.dart';
import 'features/auth/screens/acilis_ekrani.dart';
import 'features/auth/screens/giris_ekrani.dart';
import 'features/yasli/screens/yasli_ana_sayfa.dart';
import 'features/akraba/screens/akraba_ana_sayfa.dart';

void main() {
  runZonedGuarded<Future<void>>(() async {
    WidgetsFlutterBinding.ensureInitialized();

    // Yakalanmamış tüm hatalar sessizce loglanır; uygulama çökmez.
    FlutterError.onError = (details) {
      Guvenli.logla('FlutterError', details.exception, details.stack);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      Guvenli.logla('PlatformDispatcher', error, stack);
      return true;
    };

    // Firebase ve oturum kontrolü açılış ekranında beklenir (bkz. _acilis).
    runApp(const ProviderScope(child: YakinimApp()));
  }, (error, stack) {
    Guvenli.logla('runZonedGuarded', error, stack);
  });
}

/// Açılış: Firebase hazır olana kadar SÜRE SINIRI OLMADAN bekler, sonra kayıtlı
/// kullanıcıyı belirler. Yavaş cihazda zaman aşımına düşüp kayıtlı yaşlıya
/// giriş (rol seçme) ekranı göstermek yeniden kayda yol açabileceği için,
/// beklerken yalnızca açılış ekranı gösterilir.
Future<Map<String, String>?> _acilis() async {
  await _firebaseBaslat();
  final kullanici = await AuthService.girisKontrol();
  // Push bildirim servisi açılışı bekletmesin
  if (kullanici != null) {
    Guvenli.arkaPlanda(
      'NotificationService.baslat',
      () => NotificationService.baslat(kullanici['rol']!),
    );
  }
  return kullanici;
}

/// Eşzamanlı/yinelenen çağrılar aynı başlatmayı bekler; hata olursa
/// sonraki çağrı ("Tekrar dene") yeniden dener.
Future<void>? _firebaseBaslatma;

Future<void> _firebaseBaslat() {
  final f = _firebaseBaslatma ??= _firebaseBaslatIc();
  return f.catchError((Object e, StackTrace st) {
    if (identical(_firebaseBaslatma, f)) _firebaseBaslatma = null;
    return Future<void>.error(e, st);
  });
}

Future<void> _firebaseBaslatIc() async {
  if (Firebase.apps.isNotEmpty) return;
  if (kIsWeb) {
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: "AIzaSyCOlWpBC88L06h7qDXbdRk2q1UZL_nqCNk",
        authDomain: "yakinim-2d372.firebaseapp.com",
        databaseURL:
            "https://yakinim-2d372-default-rtdb.europe-west1.firebasedatabase.app",
        projectId: "yakinim-2d372",
        storageBucket: "yakinim-2d372.firebasestorage.app",
        messagingSenderId: "775940299164",
        appId: "1:775940299164:web:037cddf355f07dbd189059",
      ),
    );
  } else {
    await Firebase.initializeApp();
  }
}

class YakinimApp extends StatefulWidget {
  const YakinimApp({super.key});

  @override
  State<YakinimApp> createState() => _YakinimAppState();
}

class _YakinimAppState extends State<YakinimApp> {
  late Future<Map<String, String>?> _acilisIslemi = _acilis();

  void _tekrarDene() => setState(() => _acilisIslemi = _acilis());

  @override
  Widget build(BuildContext context) {
    final anaSayfa = FutureBuilder<Map<String, String>?>(
      future: _acilisIslemi,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const AcilisEkrani();
        }
        if (snap.hasError) {
          Guvenli.logla('acilis', snap.error!, snap.stackTrace);
          return AcilisEkrani(onTekrarDene: _tekrarDene);
        }
        final kullanici = snap.data;
        if (kullanici == null) return const GirisEkrani();
        if (kullanici['rol'] == 'yasli') return const YasliAnaSayfa();
        return const AkrabaAnaSayfa();
      },
    );

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Yakınım',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4A90D9),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: anaSayfa,
    );
  }
}