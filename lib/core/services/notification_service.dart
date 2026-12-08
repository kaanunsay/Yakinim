import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'firebase_service.dart';

/// Arka planda gelen FCM mesajları (top-level function, zorunlu).
///
/// "wake_up" sinyali Android tarafında native `WakeUpReceiver` tarafından
/// işlenir (uygulamayı öne getirir). Arka plan isolate'ında MethodChannel ve
/// WebRTC çalışmadığı için burada bilinçli olarak hiçbir iş yapılmaz.
@pragma('vm:entry-point')
Future<void> onArkaplanMesaj(RemoteMessage mesaj) async {
  debugPrint('📨 Arka plan FCM mesajı: ${mesaj.data['type']}');
}

class NotificationService {
  static final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static bool _dinleyicilerKuruldu = false;
  static String? _aktifRol;

  /// Uygulamayı başlatırken çağır. Birden fazla çağrılması güvenlidir
  /// (dinleyiciler yalnızca bir kez kurulur).
  ///
  /// Web (akraba tarafı) için push bildirim kullanılmaz: bağlantıyı akraba başlatır.
  static Future<void> baslat(String rol) async {
    if (kIsWeb) return;
    _aktifRol = rol;

    // Android 13+ bildirim izni
    final ayarlar = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    if (ayarlar.authorizationStatus == AuthorizationStatus.denied) {
      debugPrint('ℹ️ Bildirim izni reddedildi; wake-up yine de data mesajıyla çalışır.');
    }

    if (!_dinleyicilerKuruldu) {
      _dinleyicilerKuruldu = true;
      FirebaseMessaging.onBackgroundMessage(onArkaplanMesaj);
      await _yerelBildirimiKur();

      // Token yenilendiğinde güncelle
      _messaging.onTokenRefresh.listen((yeniToken) {
        final r = _aktifRol;
        if (r == null) return;
        FirebaseService.fcmTokenKaydet(yeniToken, r)
            .catchError((Object e) => debugPrint('FCM token kaydı: $e'));
      });

      // Uygulama ön plandayken gelen mesajları göster
      FirebaseMessaging.onMessage.listen(_onMesajAl);
      FirebaseMessaging.onMessageOpenedApp.listen(_onBildirimeTiklandi);
    }

    // FCM token al ve Firebase'e kaydet
    final token = await _messaging.getToken().timeout(const Duration(seconds: 20));
    if (token != null) {
      await FirebaseService.fcmTokenKaydet(token, rol);
    }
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
