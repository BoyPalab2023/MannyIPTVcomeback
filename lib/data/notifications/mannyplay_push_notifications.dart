import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/widgets.dart';

import '../../core/nav.dart' show rootNavigatorKey, ShellRoute;
import '../../screens/live_tv/matches_view.dart' show MatchPage;
import '../app_settings.dart';
import '../live_tv/sports_schedule.dart' show SportsSchedule;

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
    AppSettings.sportsAlertNBA: 'nba',
    AppSettings.sportsAlertMLB: 'mlb',
    AppSettings.sportsAlertSoccer: 'soccer',
    AppSettings.sportsAlertNFL: 'nfl',
    AppSettings.sportsAlertNHL: 'nhl',
    AppSettings.sportsAlertMMA: 'mma',
    AppSettings.sportsAlertMotorsport: 'motorsport',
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
        onDidReceiveNotificationResponse: (response) {
          final payload = response.payload;
          if (payload == null || payload.isEmpty) return;
          try {
            final data = jsonDecode(payload);
            if (data is Map<String, dynamic>) {
              unawaited(_openMatchId(data['matchId']?.toString()));
            }
          } catch (e) {
            debugPrint('MannyPlay notification payload could not be read: $e');
          }
        },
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
      FirebaseMessaging.onMessageOpenedApp.listen(_openMatchMessage);
      await _syncTopics();
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) unawaited(_openMatchMessage(initial));
    } catch (e) {
      debugPrint('MannyPlay push notifications are not configured yet: $e');
    }
  }

  static Future<void> _syncTopics() async {
    if (!_started) return;
    final messaging = FirebaseMessaging.instance;
    await _setTopic(messaging, 'mannyplay-announcements', AppSettings.announcementsEnabled.value);

    final sportsOn = AppSettings.sportsAlertsEnabled.value;
    for (final entry in _sportTopics.entries) {
      for (final kind in ['live', 'upcoming', 'scores']) {
        final eventEnabled = switch (kind) {
          'live' => AppSettings.sportsLiveAlerts.value,
          'upcoming' => AppSettings.sportsUpcomingAlerts.value,
          _ => AppSettings.sportsScoreAlerts.value,
        };
        await _setTopic(messaging, 'mannyplay-sports-${entry.value}-${kind}', sportsOn && entry.key.value && eventEnabled);
      }
    }
  }

  static Future<void> _setTopic(FirebaseMessaging messaging, String topic, bool enabled) =>
      enabled ? messaging.subscribeToTopic(topic) : messaging.unsubscribeFromTopic(topic);

  static Future<void> _openMatchMessage(RemoteMessage message) =>
      _openMatchId(message.data['matchId']?.toString());

  static Future<void> _openMatchId(String? id) async {
    if (id == null || id.isEmpty) return;
    try {
      final games = await SportsSchedule.day(DateTime.now(), refresh: true);
      final match = games.where((game) => game.id == id).firstOrNull;
      if (match == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final navigator = rootNavigatorKey.currentState;
        if (navigator != null) navigator.push(ShellRoute(child: MatchPage(match: match)));
      });
    } catch (e) {
      debugPrint('Push notification destination could not open: $e');
    }
  }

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
      payload: jsonEncode(message.data),
    );
  }
}
