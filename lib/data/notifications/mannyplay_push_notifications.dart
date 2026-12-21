import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../app_settings.dart';

/// FCM subscriptions for timely sports alerts and MannyPlay announcements.
/// Requires the Android Firebase app configuration (google-services.json).
class MannyPlayPushNotifications {
  MannyPlayPushNotifications._();

  static bool _started = false;
  static final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'mannyplay_push',
    'MannyPlay Notifications',
    description: 'Sports alerts and important MannyPlay announcements.',
    importance: Importance.high,
    playSound: true,
  );

  static final Map<Setting<bool>, String> _sportTopics = {
    AppSettings.sportsAlertNBA: 'mannyplay-sports-nba',
    AppSettings.sportsAlertMLB: 'mannyplay-sports-mlb',
    AppSettings.sportsAlertSoccer: 'mannyplay-sports-soccer',
    AppSettings.sportsAlertNFL: 'mannyplay-sports-nfl',
    AppSettings.sportsAlertNHL: 'mannyplay-sports-nhl',
    AppSettings.sportsAlertMMA: 'mannyplay-sports-mma',
    AppSettings.sportsAlertMotorsport: 'mannyplay-sports-motorsport',
  };

  static Future<void> initialize() async {
    if (_started || kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      // Firebase's Android default app is generated from google-services.json. If the
      // project has not been connected yet, leave the existing local alerts working.
      await Firebase.initializeApp();
      _started = true;

      await _local.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
      final android = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await android?.createNotificationChannel(_channel);
      await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);

      AppSettings.sportsAlertsEnabled.addListener(_syncTopics);
      AppSettings.sportsLiveAlerts.addListener(_syncTopics);
      AppSettings.sportsUpcomingAlerts.addListener(_syncTopics);
      AppSettings.sportsScoreAlerts.addListener(_syncTopics);
      AppSettings.announcementsEnabled.addListener(_syncTopics);
      for (final setting in _sportTopics.keys) {
        setting.addListener(_syncTopics);
      }

      FirebaseMessaging.onMessage.listen(_showForeground);
      await _syncTopics();
    } catch (e) {
      debugPrint('MannyPlay push notifications are not configured yet: $e');
    }
  }

  static Future<void> _syncTopics() async {
    if (!_started) return;
    final messaging = FirebaseMessaging.instance;
    await _setTopic(messaging, 'mannyplay-announcements', AppSettings.announcementsEnabled.value);

    final sportsOn = AppSettings.sportsAlertsEnabled.value;
    await _setTopic(messaging, 'mannyplay-sports-live', sportsOn && AppSettings.sportsLiveAlerts.value);
    await _setTopic(messaging, 'mannyplay-sports-upcoming', sportsOn && AppSettings.sportsUpcomingAlerts.value);
    await _setTopic(messaging, 'mannyplay-sports-scores', sportsOn && AppSettings.sportsScoreAlerts.value);
    for (final entry in _sportTopics.entries) {
      await _setTopic(messaging, entry.value, sportsOn && entry.key.value);
    }
  }

  static Future<void> _setTopic(FirebaseMessaging messaging, String topic, bool enabled) =>
      enabled ? messaging.subscribeToTopic(topic) : messaging.unsubscribeFromTopic(topic);

  static Future<void> _showForeground(RemoteMessage message) async {
    final title = message.notification?.title ?? message.data['title']?.toString();
    final body = message.notification?.body ?? message.data['body']?.toString();
    if ((title == null || title.trim().isEmpty) && (body == null || body.trim().isEmpty)) return;
    await _local.show(
      id: (message.messageId ?? '${title ?? ''}:${body ?? ''}').hashCode & 0x7fffffff,
      title: title ?? 'MannyPlay',
      body: body ?? '',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'mannyplay_push',
          'MannyPlay Notifications',
          channelDescription: 'Sports alerts and important MannyPlay announcements.',
          importance: Importance.high,
          priority: Priority.high,
          visibility: NotificationVisibility.public,
          playSound: true,
        ),
      ),
    );
  }
}
