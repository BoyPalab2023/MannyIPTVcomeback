import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../live_tv/sports_schedule.dart';
import '../../core/nav.dart' show rootNavigatorKey, ShellRoute;
import '../../screens/live_tv/matches_view.dart' show MatchPage;

/// NBA live alerts while MannyPlay is running. ESPN's scoreboard is checked once a minute;
/// each game produces one notification per install, even if the app is reopened.
class NbaLiveNotifications with WidgetsBindingObserver {
  NbaLiveNotifications._();

  static final instance = NbaLiveNotifications._();
  static const _seenKey = 'mannyplay.sports_live_notified_ids';
  static const _upcomingSeenKey = 'mannyplay.sports_upcoming_notified_ids';
  static const _scoreStateKey = 'mannyplay.sports_score_states';
  static const _channel = AndroidNotificationChannel(
    'sports_live_events',
    'Sports Live Alerts',
    description: 'Alerts for selected live sports events and score changes.',
    importance: Importance.high,
    playSound: true,
  );

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  final Set<String> _notified = {};
  Timer? _timer;
  bool _started = false;
  bool _checking = false;
  SharedPreferences? _prefs;

  Future<void> start() async {
    if (_started || kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    try {
      _prefs = await SharedPreferences.getInstance();
      _notified.addAll(_prefs?.getStringList(_seenKey) ?? const <String>[]);
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
        onDidReceiveNotificationResponse: (response) {
          final id = response.payload;
          if (id != null && id.isNotEmpty) unawaited(_openMatch(id));
        },
      );
      final launchDetails = await _plugin.getNotificationAppLaunchDetails();
      final launchPayload = launchDetails?.notificationResponse?.payload;
      if (launchDetails?.didNotificationLaunchApp == true && launchPayload != null && launchPayload.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_openMatch(launchPayload)));
      }
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await android?.createNotificationChannel(_channel);
      await android?.requestNotificationsPermission();
      await Workmanager().initialize(nbaLiveBackgroundDispatcher);
      await Workmanager().registerPeriodicTask(
        'mannyplay-nba-live-alerts',
        'nbaLiveAlerts',
        frequency: const Duration(minutes: 15),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
      await _check();
      _timer = Timer.periodic(const Duration(minutes: 1), (_) => unawaited(_check()));
    } catch (e) {
      debugPrint('NBA live notifications could not start: $e');
      _started = false;
      WidgetsBinding.instance.removeObserver(this);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _openMatch(String id) async {
    try {
      final games = await SportsSchedule.day(DateTime.now(), refresh: true);
      final match = games.where((game) => game.id == id).firstOrNull;
      if (match == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final navigator = rootNavigatorKey.currentState;
        if (navigator != null) navigator.push(ShellRoute(child: MatchPage(match: match)));
      });
    } catch (e) {
      debugPrint('NBA notification destination could not open: $e');
    }
  }

  Future<void> _check() async {
    if (!_started || _checking || WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    _checking = true;
    try {
      _notified.addAll(_prefs?.getStringList(_seenKey) ?? const <String>[]);
      await _checkSelectedSports(_plugin, _prefs!);
    } catch (e) {
      debugPrint('NBA live scoreboard check failed: $e');
    } finally {
      _checking = false;
    }
  }

  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
  }


  static Future<void> _checkSelectedSports(
    FlutterLocalNotificationsPlugin plugin,
    SharedPreferences prefs,
  ) async {
    if (!(prefs.getBool('sports.alerts.enabled') ?? true)) return;

    final liveAlerts = prefs.getBool('sports.alerts.live') ?? true;
    final upcomingAlerts = prefs.getBool('sports.alerts.upcoming') ?? false;
    final scoreAlerts = prefs.getBool('sports.alerts.scores') ?? false;
    final seenLive = (prefs.getStringList(_seenKey) ?? const <String>[]).toSet();
    final seenUpcoming = (prefs.getStringList(_upcomingSeenKey) ?? const <String>[]).toSet();
    final scoreStates = <String, String>{};
    try {
      final decoded = jsonDecode(prefs.getString(_scoreStateKey) ?? '{}');
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          if (entry.key is String && entry.value is String) {
            scoreStates[entry.key as String] = entry.value as String;
          }
        }
      }
    } catch (_) {}

    bool categoryOn(Match match) {
      final path = match.league.path;
      if (path == 'basketball/nba') return prefs.getBool('sports.alerts.nba') ?? true;
      if (path == 'baseball/mlb') return prefs.getBool('sports.alerts.mlb') ?? true;
      if (path.startsWith('soccer/')) return prefs.getBool('sports.alerts.soccer') ?? true;
      if (path == 'football/nfl' || path == 'football/college-football') return prefs.getBool('sports.alerts.nfl') ?? true;
      if (path == 'hockey/nhl') return prefs.getBool('sports.alerts.nhl') ?? true;
      if (path.startsWith('mma/')) return prefs.getBool('sports.alerts.mma') ?? true;
      if (path.startsWith('racing/')) return prefs.getBool('sports.alerts.motorsport') ?? true;
      return false;
    }

    String matchup(Match game) {
      final home = game.home;
      final away = game.away;
      return home != null && away != null
          ? '${home.short} ${home.score ?? '-'} – ${away.score ?? '-'} ${away.short}'
          : game.name;
    }

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'sports_live_events',
        'Sports Live Alerts',
        channelDescription: 'Alerts for selected live sports events and score changes.',
        importance: Importance.high,
        priority: Priority.high,
        visibility: NotificationVisibility.public,
        playSound: true,
        ticker: 'Sports event update',
      ),
    );

    final now = DateTime.now();
    final games = await SportsSchedule.day(now, refresh: true);
    for (final game in games) {
      if (!categoryOn(game)) continue;
      final id = game.id.hashCode & 0x7fffffff;
      final body = [matchup(game), game.status].where((part) => part.isNotEmpty).join(' · ');

      if (game.state == MatchState.live) {
        if (liveAlerts && seenLive.add(game.id)) {
          await plugin.show(
            id: id,
            title: '${game.league.name.toUpperCase()} LIVE NOW',
            body: body,
            payload: game.id,
            notificationDetails: details,
          );
        }

        if (scoreAlerts) {
          final score = '${game.home?.score ?? '-'}|${game.away?.score ?? '-'}|${game.status}';
          final previous = scoreStates[game.id];
          if (previous != null && previous != score) {
            await plugin.show(
              id: id,
              title: '${game.league.name.toUpperCase()} SCORE UPDATE',
              body: body,
              payload: game.id,
              notificationDetails: details,
            );
          }
          scoreStates[game.id] = score;
        }
      } else if (game.state == MatchState.upcoming && upcomingAlerts) {
        final untilStart = game.start.difference(now);
        if (untilStart > Duration.zero &&
            untilStart <= const Duration(minutes: 15) &&
            seenUpcoming.add(game.id)) {
          await plugin.show(
            id: id,
            title: '${game.league.name.toUpperCase()} STARTING SOON',
            body: '${matchup(game)} · ${game.start.toLocal()}',
            payload: game.id,
            notificationDetails: details,
          );
        }
      }
    }

    await prefs.setStringList(_seenKey, seenLive.toList());
    await prefs.setStringList(_upcomingSeenKey, seenUpcoming.toList());
    await prefs.setString(_scoreStateKey, jsonEncode(scoreStates));
  }

  /// Called by Android WorkManager in a headless isolate. Android's periodic jobs have a
  /// minimum interval of 15 minutes and can be deferred by battery policies.
  static Future<void> runBackgroundCheck() async {
    final prefs = await SharedPreferences.getInstance();
    final seen = (prefs.getStringList(_seenKey) ?? const <String>[]).toSet();
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(_channel);
    await _checkSelectedSports(plugin, prefs);
  }

}


@pragma('vm:entry-point')
void nbaLiveBackgroundDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      await NbaLiveNotifications.runBackgroundCheck();
      return true;
    } catch (e) {
      debugPrint('NBA background alert check failed: $e');
      return false;
    }
  });
}
