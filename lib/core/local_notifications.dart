import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Shows phone notifications while the app is open (new inbox items: price drops, back in stock, restock).
/// Closed-app delivery needs server push (FCM), which is not set up yet.
class LocalNotifications {
  LocalNotifications._();
  static final LocalNotifications instance = LocalNotifications._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<void> init() async {
    if (_ready) return;
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    await _plugin.initialize(settings: const InitializationSettings(android: android));
    _ready = true;
  }

  /// Asks for the Android 13+ notification permission. Returns true if allowed (or not needed).
  Future<bool> requestPermission() async {
    if (!Platform.isAndroid) return true;
    await init();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    return (await android?.requestNotificationsPermission()) ?? true;
  }

  Future<void> show({required int id, required String title, required String body}) async {
    if (!Platform.isAndroid) return;
    await init();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'ecora_inbox',
        'Ecora updates',
        channelDescription: 'Price drops, back in stock and restock alerts',
        importance: Importance.high,
        priority: Priority.high,
      ),
    );
    await _plugin.show(id: id, title: title, body: body, notificationDetails: details);
  }
}
