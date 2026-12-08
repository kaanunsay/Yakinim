import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'auth_service.dart';
import 'firebase_service.dart';
import 'webrtc_service.dart';

/// Arka planda gelen FCM mesajlarını işle (top-level function, zorunlu)
/// PRD 2.2: FCM Wake-up sinyali geldiğinde yaşlı cihazındaki arka plan dinleyicilerini uyandırır.
@pragma('vm:entry-point')
Future<void> onArkaplanMesaj(RemoteMessage mesaj) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
    final data = mesaj.data;
    if (data['type'] == 'wake_up' || data['durum'] == 'baglan') {
      final kodlar = await AuthService.eslesmeKodlariniAl();
      if (kodlar.isNotEmpty) {
        await WebRtcService.korumaServisiBaslat();
        await WebRtcService.istekleriniDinlemeBaslat(kodlar);
      }
    }
  } catch (e) {
    debugPrint('FCM wake-up işleme hatası: $e');
  }
}

class NotificationService {
  static final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  /// Uygulamayı başlatırken bir kez çağır
  static Future<void> baslat(String rol) async {
    // Arka plan handler'ı kaydet
    FirebaseMessaging.onBackgroundMessage(onArkaplanMesaj);

    // iOS / Android izin iste
    final ayarlar = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    if (ayarlar.authorizationStatus == AuthorizationStatus.denied) return;

    // Local notification kanalını kur (Android için gerekli)
    await _yerelBildirimiKur();

    // FCM token al ve Firebase'e kaydet
    final token = await _messaging.getToken();
    if (token != null) {
      await FirebaseService.fcmTokenKaydet(token, rol);
    }

    // Token yenilendiğinde güncelle
    _messaging.onTokenRefresh.listen((yeniToken) {
      FirebaseService.fcmTokenKaydet(yeniToken, rol);
    });

    // Uygulama ön plandayken gelen mesajları göster
    FirebaseMessaging.onMessage.listen(_onMesajAl);

    // Bildirime tıklanınca (uygulama arka planda ama kapalı değil)
    FirebaseMessaging.onMessageOpenedApp.listen(_onBildirimeTiklandi);
  }

  static Future<void> _yerelBildirimiKur() async {
    const AndroidInitializationSettings androidAyarlar =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const DarwinInitializationSettings iosAyarlar =
        DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const InitializationSettings ayarlar = InitializationSettings(
      android: androidAyarlar,
      iOS: iosAyarlar,
    );

    await _localNotifications.initialize(ayarlar);

    // Android 8+ için bildirim kanalı oluştur
    if (!kIsWeb && Platform.isAndroid) {
      const AndroidNotificationChannel kanal = AndroidNotificationChannel(
        'yakinim_acil_kanal',
        'Yakınım Acil Bildirimler',
        description: 'Yakınınızdan gelen acil yardım çağrıları',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
      );

      await _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(kanal);
    }
  }

  static void _onMesajAl(RemoteMessage mesaj) {
    final bildirim = mesaj.notification;
    if (bildirim == null) return;

    _localNotifications.show(
      mesaj.hashCode,
      bildirim.title ?? 'Yakınım',
      bildirim.body ?? 'Yeni bir bildirim var.',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'yakinim_acil_kanal',
          'Yakınım Acil Bildirimler',
          channelDescription: 'Yakınınızdan gelen acil yardım çağrıları',
          importance: Importance.max,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
    );
  }

  static void _onBildirimeTiklandi(RemoteMessage mesaj) {
    // İleride bildirime tıklanınca yönlendirme eklenebilir
  }
}
