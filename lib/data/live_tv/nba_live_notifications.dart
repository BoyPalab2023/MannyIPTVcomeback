import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../live_tv/sports_schedule.dart';
import '../../core/nav.dart' show rootNavigatorKey;
import '../../core/nav.dart' show ShellRoute;
import '../../screens/live_tv/matches_view.dart' show MatchPage;

/// NBA live alerts while MannyPlay is running. ESPN's scoreboard is checked once a minute;
/// each game produces one notification per install, even if the app is reopened.
class NbaLiveNotifications with WidgetsBindingObserver {
  NbaLiveNotifications._();

  static final instance = NbaLiveNotifications._();
  static const _seenKey = 'mannyplay.nba_live_notified_ids';
  static const _channel = AndroidNotificationChannel(
    'nba_live_games',
    'NBA Live Games',
    description: 'Alerts when an NBA game goes live.',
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
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await android?.createNotificationChannel(_channel);
      await android?.requestNotificationsPermission();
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
      final games = await SportsSchedule.nbaToday(refresh: true);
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
      final games = await SportsSchedule.nbaToday(refresh: true);
      for (final game in games) {
        if (game.state != MatchState.live || _notified.contains(game.id)) continue;
        final home = game.home;
        final away = game.away;
        final matchup = home != null && away != null
            ? '${home.short} ${home.score ?? '-'} – ${away.score ?? '-'} ${away.short}'
            : game.name;
        final body = [matchup, game.status].where((part) => part.isNotEmpty).join(' · ');
        await _plugin.show(
          id: game.id.hashCode & 0x7fffffff,
          title: '🏀 NBA LIVE NOW',
          body: body,
          payload: game.id,
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              'nba_live_games',
              'NBA Live Games',
              channelDescription: 'Alerts when an NBA game goes live.',
              importance: Importance.high,
              priority: Priority.high,
              visibility: NotificationVisibility.public,
              playSound: true,
              ticker: 'NBA game is live',
            ),
          ),
        );
        _notified.add(game.id);
      }
      await _prefs?.setStringList(_seenKey, _notified.toList());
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
}
