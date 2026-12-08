import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/services/auth_service.dart';
import 'core/services/notification_service.dart';
import 'core/utils/guvenli.dart';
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

    await Guvenli.dene<void>(
      'Firebase.initializeApp',
      _firebaseBaslat,
      varsayilan: null,
      zamanAsimi: const Duration(seconds: 15),
    );

    final kullanici = await Guvenli.dene<Map<String, String>?>(
      'girisKontrol',
      AuthService.girisKontrol,
      varsayilan: null,
      zamanAsimi: const Duration(seconds: 15),
    );

    runApp(
      ProviderScope(
        child: YakinimApp(kullanici: kullanici),
      ),
    );

    // Push bildirim servisi açılışı bekletmesin: runApp'ten sonra arka planda başlat.
    if (kullanici != null) {
      Guvenli.arkaPlanda(
        'NotificationService.baslat',
        () => NotificationService.baslat(kullanici['rol']!),
      );
    }
  }, (error, stack) {
    Guvenli.logla('runZonedGuarded', error, stack);
  });
}

Future<void> _firebaseBaslat() async {
  if (Firebase.apps.isNotEmpty) return;
  if (kIsWeb) {
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: "AIzaSyAHdmt0aOrCRIlU0rPsRl1JasY9DauJJ8M",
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

class YakinimApp extends StatelessWidget {
  final Map<String, String>? kullanici;
  const YakinimApp({super.key, this.kullanici});

  @override
  Widget build(BuildContext context) {
    Widget anaSayfa;

    if (kullanici == null) {
      anaSayfa = const GirisEkrani();
    } else if (kullanici!['rol'] == 'yasli') {
      anaSayfa = const YasliAnaSayfa();
    } else {
      anaSayfa = const AkrabaAnaSayfa();
    }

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