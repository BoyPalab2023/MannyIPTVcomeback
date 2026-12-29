import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/manny_icon.dart';
import 'package:flutter/services.dart';
import 'package:vlc_player/vlc_player.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/layout.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/theme.dart';
import '../../data/discord/discord_status.dart';
import '../../data/playback/audio_focus.dart';
import '../../data/playback/player_engine.dart';
import '../../data/live_tv/live_tv.dart';
import '../../data/live_tv/last_watched_live_channel.dart';
import '../../data/live_tv/live_favorites.dart';
import '../../models/iptv/iptv_models.dart';
import '../../mpv/mpv.dart';
import '../../data/app_settings.dart';
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_traversal.dart';
import '../../dpad/input_mode_tracker.dart';
import '../../widgets/audiobook_widgets.dart' show SeekBar;
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart';
import '../player/picture_shape.dart';
import '../player/picture_shape_button.dart';
import '../player/volume_slider.dart';
import '../shell/shell.dart' show WindowBar;

Future<void> openLivePlayer(
  BuildContext context,
  List<LiveItem> items,
  int index, {
  bool forceLandscape = false,
}) {
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (_, _, _) => LiveTvPlayerPage(items: items, index: index, forceLandscape: forceLandscape),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
}

/// Full-screen video. Controls fade after a few idle seconds. Space plays / pauses, ↑ ↓ change
/// channel, F toggles full screen, M mutes, C shows the channel list, Esc leaves.
///
/// With a D-pad it has the film player's two states (see DpadPicture). The picture in charge:
/// Up and Down change channel as always (and a remote's channel keys do too), OK brings the
/// controls up. The controls shown: arrows move between them, Back hides them, Back again
/// leaves. The channel list opens in place and keeps the arrows while it is open.
class LiveTvPlayerPage extends StatefulWidget {
  const LiveTvPlayerPage({
    super.key,
    required this.items,
    required this.index,
    this.initialPosition,
    this.startPaused = false,
    this.forceLandscape = false,
    this.embedded = false,
    this.embeddedFullscreen = false,
    this.onToggleFullscreen,
    this.onExit,
    this.onPlayingChanged,
  });
  final List<LiveItem> items;
  final int index;
  final Duration? initialPosition;
  final bool startPaused;
  final bool forceLandscape;
  final bool embedded;
  final bool embeddedFullscreen;
  final VoidCallback? onToggleFullscreen;
  final VoidCallback? onExit;
  final ValueChanged<bool>? onPlayingChanged;

  @override
  State<LiveTvPlayerPage> createState() => _LiveTvPlayerPageState();
}

class _LiveTvPlayerPageState extends State<LiveTvPlayerPage> with WidgetsBindingObserver {
  /// Android stopped the app (Home, the TV going to sleep): the channel stops playing, as a
  /// film does. (Not in picture-in-picture, where the app is only paused.)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused || defaultTargetPlatform != TargetPlatform.android) return;
    if (Pip.active.value || !_playing) return;
    unawaited(_player.pause());
  }

  // Windows Live TV uses LibVLC; every other platform keeps the existing MPV/Media3 path.
  bool get _useWindowsVlc => defaultTargetPlatform == TargetPlatform.windows;
  late final _player = Player(useExoPlayer: PlayerEngine.forFullScreen);
  late final _display = DisplayMatch(_player);
  bool _displayTried = false;
  late final VlcPlayerController _vlcPlayer = VlcPlayerController(
    autoPlay: false,
    eventThrottleInterval: const Duration(milliseconds: 250),
  );
  double get _volumeTop => _useWindowsVlc ? 100 : volumeTopOf(_player);

  void _onVlcChanged() {
    if (!mounted) return;
    final value = _vlcPlayer.value;
    final position = value.position;
    if (position != _position.value) _moved();
    if ((position - _position.value).abs() >= const Duration(milliseconds: 200)) {
      _position.value = position;
    }
    _duration.value = value.duration;
    setState(() {
      _playing = value.isPlaying;
      _buffering = value.isBuffering || value.state == VlcPlaybackState.opening;
      if (value.hasError) _error = value.errorDescription ?? 'LibVLC playback failed';
    });
    // Live IPTV sources should not naturally end. VLC can report a stopped/ended
    // state when a network input drops without producing a structured error.
    // Reopen immediately instead of leaving the picture and audio dead until
    // the slower no-progress watchdog fires.
    if ((value.hasError ||
            value.state == VlcPlaybackState.ended ||
            value.state == VlcPlaybackState.stopped) &&
        _item.live &&
        !_userPaused &&
        !_reconnecting &&
        !_openingChannel) {
      unawaited(_reconnect());
    }
    _discord();
  }
  final _subs = <StreamSubscription<Object?>>[];
  final _position = ValueNotifier(Duration.zero);
  final _duration = ValueNotifier(Duration.zero);

  late int _index = widget.index;
  bool _playing = false;
  bool _buffering = true;
  bool _chrome = true;
  bool _list = false;
  bool _fullscreen = false;
  double _volume = 100;
  double _lastVolume = 100;
  bool _gestureActive = false;
  bool _gestureBrightness = false;
  double _gestureStartValue = 0.5;
  double _gestureValue = 0.5;
  double _gestureStartY = 0;
  double _gestureHeight = 1;
  double _brightness = 0.5;
  String? _error;
  Future<List<EpgEntry>>? _epg;
  Timer? _hide;

  // ── reconnecting by itself (a tester's ask, 2026-12-10: a live channel that stopped, froze or
  // dropped stayed so until it was picked again) ──
  bool _userPaused = false; // paused on purpose: a stop is not a drop
  int _reconnects = 0; // tries in a row since it last played a while
  bool _reconnecting = false;
  bool _openingChannel = false;
  int _reconnectGeneration = 0;
  bool _reconnectOpenFailed = false;
  Timer? _watchdog;
  Timer? _settled; // it has played long enough since a try: the count starts again
  DateTime _movedAt = DateTime.now(); // when the picture last moved on
  bool _movedSinceOpen = false;
  static const _tries = 6;

  // MPV and Media3 both own asynchronous native player state. Keep channel opens in
  // order, and let only the newest request update the UI or trigger a reconnect.
  int _openRequest = 0;
  Future<void> _openQueue = Future<void>.value();

  LiveItem get _item => widget.items[_index];

  // The picture's shape (the button beside the controls; the film player's Aspect ratio): Fit,
  // Fill or Stretch as last picked on this device, a fixed shape until the player closes.
  PictureShape _shape = rememberedPictureShape();
  final _videoBox = GlobalKey();

  Size? get _box => (_videoBox.currentContext?.findRenderObject() as RenderBox?)?.size;

  void _nextShape() {
    final s = nextPictureShape(_shape);
    keepPictureShape(s);
    setState(() => _shape = s);
    if (!_useWindowsVlc) unawaited(applyPictureShape(_player, s, _box));
    _poke();
  }

  late final _picture = DpadPicture(
    debugLabel: 'live player',
    // Up and Down are the picture's own (they change channel), and for something that is
    // not live so are Left and Right (they seek)
    ownsKey: (key) => key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown || !_item.live,
    onChanged: () {
      if (mounted) setState(() {});
    },
    onKeyOnControls: () {
      if (mounted && _chrome) _poke();
    },
  );
  final _listRegion = DpadRegionNode(debugLabel: 'channels');

  /// OK (and for a live channel Left or Right) on the picture: the controls come up and,
  /// with a D-pad, focus goes onto them, Play first, or into the channel list if it is open.
  void _enterControls() {
    _poke();
    _picture.toControls(shown: () => mounted && _chrome);
  }

  void _seekBy(int seconds) {
    final to = _position.value + Duration(seconds: seconds);
    final target = to < Duration.zero ? Duration.zero : to;
    if (_useWindowsVlc) {
      unawaited(_vlcPlayer.seekTo(target));
    } else {
      unawaited(_player.seek(target));
    }
    _poke();
  }

  /// Back by key. One thing per press. With a D-pad: close the channel list if it is open,
  /// else hide the controls and return to the picture; otherwise what Back always did.
  void _backKey() {
    if (_list && DpadPicture.dpad) return setState(() => _list = false);
    if (_chrome && _picture.backToPicture(shown: _error == null && !_buffering && !_reconnecting)) {
      _hide?.cancel();
      setState(() {
        _chrome = false;
        _list = false;
      });
      return;
    }
    _back();
  }

  @override
  void didUpdateWidget(covariant LiveTvPlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.embedded || !oldWidget.embedded || widget.items.isEmpty ||
        oldWidget.items.isEmpty || widget.index < 0 || widget.index >= widget.items.length ||
        oldWidget.index < 0 || oldWidget.index >= oldWidget.items.length) return;
    final oldUrl = oldWidget.items[oldWidget.index].url;
    final newUrl = widget.items[widget.index].url;
    if (oldUrl != newUrl) {
      _switchTo(widget.index);
    } else if (_index != widget.index) {
      _index = widget.index;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (defaultTargetPlatform == TargetPlatform.android && !PlatformDetector.isTV()) {
      unawaited(_loadGestureBrightness());
    }
    // M3U channel selection can explicitly request landscape playback; otherwise
    // honor the user's existing Settings > Appearance sideways preference.
    if (_turnable && (widget.forceLandscape || AppSettings.playSideways.value)) {
      _turned = true;
      unawaited(SystemChrome.setPreferredOrientations(
        const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      ));
    }
    if (_useWindowsVlc) {
      _vlcPlayer.addListener(_onVlcChanged);
    } else {
      // Live TV uses the same Media3 -> MPV compatibility handover as full-screen VOD.
      if (_player.playerType == 'exoplayer') {
        unawaited(_player.setAllowMpvFallback(PlayerEngine.handOver));
      }
      _subs
        ..add(_player.streams.playing.listen((v) {
          setState(() => _playing = v);
          widget.onPlayingChanged?.call(v);
          _discord();
        }))
        ..add(_player.streams.buffering.listen((v) => setState(() => _buffering = v)))
        ..add(_player.streams.completed.listen((done) {
          // a live channel doesn't end: one that says it has, dropped
          if (done && _item.live && !_userPaused && !_openingChannel) unawaited(_reconnect());
        }))
        ..add(_player.streams.position.listen((p) {
          if (p != _position.value) _moved();
          if ((p - _position.value).abs() >= const Duration(milliseconds: 200)) _position.value = p;
          if (!_item.live && DateTime.now().difference(_toldDiscord) > const Duration(seconds: 10)) _discord();
        }))
        ..add(_player.streams.duration.listen((d) => _duration.value = d))
        ..add(_player.streams.error.listen((e) {
          if (!_openingChannel && _item.live && !_userPaused && _reconnects < _tries) {
            unawaited(_reconnect());
            return;
          }
          setState(() => _error = e.message);
        }));
    }
    _watchdog = Timer.periodic(const Duration(seconds: 2), (_) => _checkLive());
    LiveFavorites.load();
    // After the first frame: claiming focus updates the shell's mini player.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open(initialSeek: widget.initialPosition, play: !widget.startPaused);
    });
    _picture.attach();
    _poke();
  }

  // ── turning the screen (a phone or a tablet in the hand), as the film player does ──

  bool _turned = false;

  bool get _turnable => (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) && !PlatformDetector.isTV();

  /// The screen turns the other way and stays so while the channel is open, even with the
  /// phone's rotation lock on.
  void _turn() {
    final size = MediaQuery.sizeOf(context);
    _turned = true;
    unawaited(SystemChrome.setPreferredOrientations(
      size.width > size.height ? const [DeviceOrientation.portraitUp] : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    ));
    _poke();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hide?.cancel();
    _watchdog?.cancel();
    _settled?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    // Keep the M3U browser underneath in landscape after playback closes.
    // Other playback routes return to the device's normal orientation behavior.
    if (_turned) {
      unawaited(SystemChrome.setPreferredOrientations(
        widget.forceLandscape
            ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
            : const [],
      ));
    }
    if (_fullscreen && isDesktopNative) windowManager.setFullScreen(false);
    AudioFocus.release(this);
    DiscordStatus.channel.hide(this);
    _picture.dispose();
    _listRegion.dispose();
    if (_useWindowsVlc) {
      _vlcPlayer.removeListener(_onVlcChanged);
      // The plugin's dispose method returns void (unlike MPV's async dispose).
      _vlcPlayer.dispose();
    } else {
      // Restore the display hint before disposing the player that owns it.
      unawaited(_display.restore().then((_) => _player.dispose()));
    }
    _position.dispose();
    _duration.dispose();
    super.dispose();
  }

  /// When this channel was tuned in, and when Discord was last told (data/discord).
  DateTime _tunedAt = DateTime.now();
  DateTime _toldDiscord = DateTime.fromMillisecondsSinceEpoch(0);

  /// Your Discord status, on a computer: the channel, and how long it has been on.
  void _discord() {
    if (!DiscordStatus.here || !mounted) return;
    _toldDiscord = DateTime.now();
    final it = _item;
    DiscordStatus.channel.show(
      this,
      NowChannel(
        name: it.title,
        logo: discordImage(it.logo),
        live: it.live,
        paused: !_playing && !_buffering,
        since: _tunedAt,
        position: _position.value,
        duration: _duration.value,
        at: _toldDiscord,
      ),
    );
  }

  Future<void> _open({Duration? initialSeek, bool play = true}) async {
    final request = ++_openRequest;
    final item = _item;
    _openingChannel = true;

    AudioFocus.claim(this, _pausedElsewhere);
    _userPaused = !play;
    if (item.live) unawaited(LastWatchedLiveChannel.save(item));
    _movedAt = DateTime.now();
    _movedSinceOpen = false;
    setState(() {
      _error = null;
      _buffering = true;
      _epg = item.epg?.call();
    });
    _tunedAt = DateTime.now();
    _discord();

    // A channel can be selected again before the previous native open has finished.
    // Queue native opens so an older request cannot replace a newer channel midway
    // through MPV/Media3 setup. Requests that have not started are skipped if stale.
    final previous = _openQueue;
    final finished = Completer<void>();
    _openQueue = finished.future;
    await previous;
    try {
      if (!mounted || request != _openRequest) return;

      // (Media3 introduces itself to the provider the way mpv does, so a line that plays on one
      // plays on the other. An LG TV's player too: it cannot be told what to call itself, so
      // the channel is asked for through the relay on this device, which says it for it.)
      if (_useWindowsVlc) {
        await _vlcPlayer.setMedia(
          VlcMediaSource(
            uri: Uri.parse(item.url),
            // M3U providers commonly require a browser-like HTTP client and
            // benefit from a larger live buffer. Without these, some servers
            // close the short initial connection and VLC stops after a frame.
            httpHeaders: const {
              'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0.0.0 Safari/537.36 MannyPlay',
              'Accept': '*/*',
            },
            mediaOptions: const [
              ':network-caching=3000',
              ':live-caching=3000',
              ':http-reconnect',
            ],
          ),
          autoPlay: play,
        );
      } else {
        await _display.restore();
        _displayTried = false;
        final asMpv = _player.playerType == 'exoplayer' || _player.playerType == 'webos' || _player.playerType == 'tizen';
        final start = !item.live && initialSeek != null && initialSeek > Duration.zero ? initialSeek : null;
        await _player.open(
          Media(item.url, headers: asMpv ? const {'User-Agent': 'libmpv'} : null, start: start),
          play: play,
          isLive: item.live,
        );
        if (mounted && request == _openRequest) {
          unawaited(applyPictureShape(_player, _shape, _box));
          if (item.live && play) unawaited(_matchLiveDisplay(request));
        }
      }
    } catch (e) {
      if (!mounted || request != _openRequest) return;
      if (item.live && !_userPaused) {
        if (_reconnecting) {
          // Let the bounded retry loop decide whether another attempt is available.
          _reconnectOpenFailed = true;
        } else if (_reconnects < _tries) {
          unawaited(_reconnect());
        } else {
          setState(() => _error = '$e');
        }
      } else {
        setState(() => _error = '$e');
      }
    } finally {
      if (mounted && request == _openRequest) _openingChannel = false;
      finished.complete();
    }
  }

  /// Match a live channel's display cadence when the user enabled refresh-rate matching.
  /// HLS/TS metadata may arrive after open, so retry briefly rather than assuming 60 fps.
  Future<void> _matchLiveDisplay(int request) async {
    if (!AppSettings.matchRefreshRate.value || _displayTried || !mounted || !_item.live) return;
    _displayTried = true;
    var fps = 0.0;
    var width = 0;
    var height = 0;
    for (var attempt = 0; attempt < 6 && fps <= 0; attempt++) {
      if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted || request != _openRequest) return;
      try {
        fps = double.tryParse(await _player.getProperty('container-fps') ?? '') ?? 0;
        width = double.tryParse(await _player.getProperty('dwidth') ?? '')?.round() ?? width;
        height = double.tryParse(await _player.getProperty('dheight') ?? '')?.round() ?? height;
      } catch (_) {}
    }
    if (!mounted || request != _openRequest || fps <= 0) return;
    await _display.match(fps: fps, duration: _duration.value, width: width, height: height);
  }

  void _switchTo(int nextIndex) {
    if (nextIndex < 0 || nextIndex >= widget.items.length) return;
    // A retry belongs to the channel that failed, never to the next channel the user picks.
    // Invalidate its delayed timer and any stale open completion before starting the new source.
    _reconnectGeneration++;
    _settled?.cancel();
    _reconnects = 0;
    _reconnecting = false;
    _reconnectOpenFailed = false;
    _userPaused = false;
    _index = nextIndex;
    _openingChannel = true;
    setState(() {
      _error = null;
      _buffering = true;
      _playing = false;
    });
    unawaited(_open());
    _poke();
  }

  void _zap(int dir) {
    if (widget.items.length < 2) return;
    _switchTo((_index + dir) % widget.items.length);
  }

  void _toggle() {
    if (!_playing) AudioFocus.claim(this, _pausedElsewhere);
    _userPaused = _playing;
    if (!_userPaused) _movedAt = DateTime.now(); // (a resumed channel has its time to get going)
    if (_useWindowsVlc) {
      unawaited(_playing ? _vlcPlayer.pause() : _vlcPlayer.play());
    } else {
      _player.playOrPause();
    }
    _poke();
  }

  /// Something else started playing: this stops, on purpose.
  void _pausedElsewhere() {
    _userPaused = true;
    if (_useWindowsVlc) {
      unawaited(_vlcPlayer.pause());
    } else {
      _player.pause();
    }
  }

  /// The picture moved on: it is playing.
  void _moved() {
    _movedAt = DateTime.now();
    _movedSinceOpen = true;
    if (_reconnects > 0 && !(_settled?.isActive ?? false)) {
      _settled = Timer(const Duration(seconds: 20), () {
        _reconnects = 0;
        if (mounted) setState(() {});
      });
    }
    if (_reconnecting || _error != null) {
      setState(() {
        _reconnecting = false;
        _error = null;
      });
    }
  }

  /// Every two seconds, for a live channel that should be playing: one whose picture hasn't
  /// moved on for a while (loading that never ends, a frozen picture, a stop it didn't ask
  /// for) is opened again.
  void _checkLive() {
    if (!mounted || !_item.live || _userPaused || _reconnecting || _error != null) return;
    // (a channel just tuned in has longer to get going than one that was playing)
    // Local playlists can take up to 30 seconds to establish a live stream; don't
    // restart a slow but still-starting channel before that initial window has elapsed.
    final allowed = _movedSinceOpen ? const Duration(seconds: 12) : const Duration(seconds: 40);
    if (DateTime.now().difference(_movedAt) > allowed) unawaited(_reconnect());
  }

  /// Opens the channel again, after a wait that grows with each try (2, 4, 8, 16 seconds...);
  /// after [_tries] in a row, it says it isn't playing (Retry, Next channel).
  Future<void> _reconnect() async {
    if (!mounted || _reconnecting || _openingChannel) return;
    _settled?.cancel();
    if (_reconnects >= _tries) {
      setState(() => _error ??= "The channel stopped and didn't come back");
      return;
    }
    final generation = ++_reconnectGeneration;
    final index = _index;
    _reconnects++;
    _reconnectOpenFailed = false;
    setState(() => _reconnecting = true);
    await Future<void>.delayed(Duration(seconds: math.min(2 << (_reconnects - 1), 20)));
    if (!mounted || generation != _reconnectGeneration || index != _index || !_reconnecting) return;
    await _open();
    // A user may have switched channels while the native player was opening. A stale retry
    // must not clear the new channel's loading state or schedule another reconnect.
    if (!mounted || generation != _reconnectGeneration || index != _index) return;
    final failed = _reconnectOpenFailed;
    setState(() {
      _reconnecting = false;
      if (failed && _reconnects >= _tries) {
        _error ??= "The channel stopped and didn't come back";
      }
    });
    _movedAt = DateTime.now();
    if (failed && _reconnects < _tries) unawaited(_reconnect());
  }

  Future<void> _loadGestureBrightness() async {
    try {
      final value = await ScreenBrightness.instance.system;
      if (mounted && value >= 0 && value <= 1) _brightness = value;
    } catch (_) {
      // Brightness gestures remain available when the device does not expose this value.
    }
  }

  void _startGesture(DragStartDetails details, Size size) {
    if (defaultTargetPlatform != TargetPlatform.android || PlatformDetector.isTV() || _list) return;
    _gestureBrightness = details.localPosition.dx < size.width / 2;
    _gestureHeight = size.height.clamp(1.0, double.infinity).toDouble();
    _gestureStartY = details.localPosition.dy;
    _gestureStartValue = _gestureBrightness ? _brightness : _volume;
    _gestureValue = _gestureStartValue;
    setState(() => _gestureActive = true);
    _poke();
  }

  void _updateGesture(DragUpdateDetails details) {
    if (!_gestureActive || _list) return;
    final fraction = (_gestureStartY - details.localPosition.dy) / _gestureHeight;
    if (_gestureBrightness) {
      final next = (_gestureStartValue + fraction).clamp(0.02, 1.0).toDouble();
      _brightness = next;
      _gestureValue = next;
      unawaited(ScreenBrightness.instance.setApplicationScreenBrightness(next).catchError((_) {}));
    } else {
      final next = (_gestureStartValue + fraction * _volumeTop).clamp(0.0, _volumeTop).toDouble();
      _gestureValue = next;
      _setVolume(next);
    }
    if (mounted) setState(() {});
  }

  void _endGesture(DragEndDetails details) {
    if (_gestureActive && mounted) setState(() => _gestureActive = false);
  }

  void _setVolume(double v) {
    setState(() => _volume = v.clamp(0.0, _volumeTop));
    if (_useWindowsVlc) {
      unawaited(_vlcPlayer.setVolume(_volume.round()));
    } else {
      unawaited(_player.setVolume(_volume));
    }
  }

  void _mute() {
    if (_volume > 0) {
      _lastVolume = _volume;
      _setVolume(0);
    } else {
      _setVolume(_lastVolume == 0 ? 100 : _lastVolume);
    }
  }

  Future<void> _toggleFullscreen() async {
    if (!isDesktopNative) return;
    _fullscreen = !_fullscreen;
    await windowManager.setFullScreen(_fullscreen);
    setState(() {});
  }

  void _back() {
    if (widget.embedded) {
      if (widget.embeddedFullscreen) {
        widget.onToggleFullscreen?.call();
      } else {
        widget.onExit?.call();
      }
      return;
    }
    if (_fullscreen) {
      _toggleFullscreen();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  /// Double-click is worked out by hand: a GestureDetector onDoubleTap holds every click on the
  /// screen (buttons included) for ~300ms while it waits for a second one.
  DateTime? _lastTap;
  bool _isDoubleTap() {
    final now = DateTime.now();
    final hit = _lastTap != null && now.difference(_lastTap!) < const Duration(milliseconds: 300);
    _lastTap = hit ? null : now;
    return hit;
  }

  /// Shows the controls and restarts the idle timer. The channel list goes with the rest of
  /// the controls (it used to stay up until it was closed by hand), a little later while it is
  /// open, since it is being read; moving in it or scrolling it keeps it up.
  void _poke() {
    _hide?.cancel();
    if (!_chrome) setState(() => _chrome = true);
    _hide = Timer(Duration(seconds: _list ? 8 : 4), () {
      if (mounted && _playing) {
        setState(() {
          _chrome = false;
          _list = false;
        });
        _picture.toPicture(); // a control that is no longer shown must not keep focus
      }
    });
  }

  void _toggleList() {
    setState(() => _list = !_list);
    _poke();
  }

  @override
  Widget build(BuildContext context) {
    final phone = PlatformDetector.isMobile(context) && Layout.isPhone(context);
    final landscape = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
    final compactEpg = landscape || PlatformDetector.isTV();
    final top = _fullscreen ? 0.0 : Layout.windowChrome(context);
    final seek = AppSettings.seekSeconds.value;
    // the channel list opened or closed since the last build: focus follows it
    _picture.menuIs(_list ? _listRegion : null, returned: _poke);
    return CallbackShortcuts(
      bindings: {
        // Back: Escape, a remote's Back, a controller's B. Held, it is still one Back.
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.goBack, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.browserBack, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.gameButtonB, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.space): _toggle,
        const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullscreen,
        const SingleActivator(LogicalKeyboardKey.keyM): _mute,
        const SingleActivator(LogicalKeyboardKey.keyC): _toggleList,
        // a remote's own keys, wherever focus is
        const SingleActivator(LogicalKeyboardKey.channelUp, includeRepeats: false): () => _zap(1),
        const SingleActivator(LogicalKeyboardKey.channelDown, includeRepeats: false): () => _zap(-1),
        const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious, includeRepeats: false): () => _zap(-1),
        const SingleActivator(LogicalKeyboardKey.mediaTrackNext, includeRepeats: false): () => _zap(1),
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause, includeRepeats: false): _toggle,
        const SingleActivator(LogicalKeyboardKey.mediaPlay, includeRepeats: false): () {
          if (!_playing) _toggle();
        },
        const SingleActivator(LogicalKeyboardKey.mediaPause, includeRepeats: false): () {
          if (_playing) _toggle();
        },
        // With focus on the picture (the controls hidden, or a mouse in charge) Up and Down
        // change channel, as always. With focus on a control they move between controls.
        if (_picture.onPicture) ...{
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _zap(-1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _zap(1),
          if (_item.live) ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft, includeRepeats: false): _enterControls,
            const SingleActivator(LogicalKeyboardKey.arrowRight, includeRepeats: false): _enterControls,
          } else ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seekBy(-seek),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seekBy(seek),
          },
          const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.select, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false): _enterControls,
        },
      },
      child: Focus(
        focusNode: _picture.node,
        autofocus: true,
        child: Scaffold(
          // Transparent: the video is a native surface *behind* Flutter (the player).
          backgroundColor: Colors.transparent,
          body: MouseRegion(
            cursor: _chrome ? MouseCursor.defer : SystemMouseCursors.none,
            onHover: (_) => _poke(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // (a click brings the controls up or puts them away, as in the film player; a double
              // click is full screen)
              onVerticalDragStart: (details) => _startGesture(details, MediaQuery.sizeOf(context)),
              onVerticalDragUpdate: _updateGesture,
              onVerticalDragEnd: _endGesture,
              onVerticalDragCancel: () { if (mounted) setState(() => _gestureActive = false); },
              onTap: () {
                if (widget.embedded) {
                  widget.onToggleFullscreen?.call();
                  _poke();
                } else if (_isDoubleTap()) {
                  _toggleFullscreen();
                } else if (_chrome) {
                  setState(() {
                    _chrome = false;
                    _list = false;
                  });
                } else {
                  _poke();
                }
              },
              child: Stack(children: [
                Positioned.fill(
                  child: KeyedSubtree(
                    key: _videoBox,
                    child: _useWindowsVlc
                        ? ValueListenableBuilder(
                            valueListenable: _vlcPlayer,
                            builder: (context, value, _) {
                              // Keep the native Windows VLC widget in one stable element tree.
                              // The previous implementation switched between a bare
                              // SizedBox/VlcPlayer and a ClipRect/FittedBox/VlcPlayer when
                              // videoSize became available. That reparented the native
                              // video surface during startup and could stop both picture
                              // and audio on Windows.
                              final videoSize = value.videoSize;
                              final validVideo = videoSize != null &&
                                  videoSize.width.isFinite &&
                                  videoSize.height.isFinite &&
                                  videoSize.width > 0 &&
                                  videoSize.height > 0;
                              return LayoutBuilder(
                                builder: (context, constraints) {
                                  final viewportAspect =
                                      constraints.maxHeight > 0
                                          ? constraints.maxWidth / constraints.maxHeight
                                          : 16 / 9;
                                  final sourceAspect = validVideo
                                      ? videoSize.width / videoSize.height
                                      : viewportAspect;
                                  final aspect = switch (_shape) {
                                    PictureShape.wide => 16 / 9,
                                    PictureShape.square => 4 / 3,
                                    PictureShape.cinema => 21 / 9,
                                    _ => sourceAspect,
                                  };
                                  final fit = switch (_shape) {
                                    PictureShape.fill => BoxFit.cover,
                                    PictureShape.stretch => BoxFit.fill,
                                    _ => BoxFit.contain,
                                  };
                                  return ClipRect(
                                    child: FittedBox(
                                      fit: fit,
                                      clipBehavior: Clip.hardEdge,
                                      child: SizedBox(
                                        width: aspect * 1000,
                                        height: 1000,
                                        child: VlcPlayer(
                                          controller: _vlcPlayer,
                                          fit: VlcVideoFit.fill,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          )                        : VyseVideo(player: _player),
                  ),
                ),
                if (_gestureActive)
                  Center(
                    child: IgnorePointer(
                      child: Container(
                        width: 156,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .72), borderRadius: BorderRadius.circular(24)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          MannyIcon.data(icon: _gestureBrightness ? Icons.brightness_6_rounded : Icons.volume_up_rounded, color: Colors.white, size: 23),
                          const SizedBox(width: 13),
                          Expanded(child: ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: LinearProgressIndicator(
                              minHeight: 5,
                              value: (_gestureBrightness ? _gestureValue : _gestureValue / _volumeTop).clamp(0.0, 1.0),
                              backgroundColor: Colors.white.withValues(alpha: .28),
                              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                            ),
                          )),
                        ]),
                      ),
                    ),
                  ),
                if ((_buffering || _reconnecting) && _error == null)
                  Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      SizedBox.square(dimension: 36, child: CircularProgressIndicator(strokeWidth: 2.6, color: VyseColors.accent)),
                      if (_reconnecting) ...[
                        const SizedBox(height: 14),
                        Text(
                          _reconnects > 1 ? 'Reconnecting… (try $_reconnects of $_tries)' : 'Reconnecting…',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white, shadows: [Shadow(blurRadius: 8)]),
                        ),
                      ],
                    ]),
                  ),
                if (_error != null) Center(child: _errorCard()),
                // Top: back, title, LIVE.
                _fade(
                  Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(phone ? 12 : 24, top + 12, phone ? 12 : 24, 40),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xCC000000), Color(0x00000000)],
                        ),
                      ),
                      child: DpadRail(onEdge: _picture.toWindowBar, child: Row(children: [
                        GlassIconButton(icon: Icons.arrow_back_rounded, label: 'Back (Esc)', size: 40, onTap: _back),
                        const SizedBox(width: 14),
                        if (_item.logo != null && _item.logo!.isNotEmpty) ...[
                          SizedBox(width: 44, height: 32, child: NetImage(url: _item.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 44))),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                            Text(_item.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                            if (_item.subtitle != null)
                              Text(_item.subtitle!,
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: VyseDark.textDim)),
                          ]),
                        ),
                        if (_item.live) const _LiveBadge(),
                        // Its star, for a channel from a portal, a playlist or the Favorites list.
                        // (Only a portal's had one, and only in the portal's own list.)
                        if (_item.favoriteKey case final key?) ...[
                          const SizedBox(width: 10),
                          ValueListenableBuilder<Set<String>>(
                            valueListenable: LiveFavorites.ids,
                            builder: (context, ids, _) {
                              final on = ids.contains(key);
                              return GlassIconButton(
                                icon: on ? Icons.star_rounded : Icons.star_border_rounded,
                                label: on ? 'Remove from favorites' : 'Add to favorites',
                                size: 40,
                                onTap: () => LiveFavorites.toggleChannel(FavoriteChannel(key: key, title: _item.title, url: _item.url, logo: _item.logo, from: _item.subtitle)),
                              );
                            },
                          ),
                        ],
                        if (_turnable) ...[
                          const SizedBox(width: 10),
                          Builder(builder: (context) {
                            final sideways = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
                            return GlassIconButton(
                              icon: sideways ? Icons.stay_current_portrait_rounded : Icons.screen_rotation_rounded,
                              label: sideways ? 'Turn upright' : 'Turn sideways',
                              size: 40,
                              onTap: _turn,
                            );
                          }),
                        ],
                        if (widget.items.length > 1) ...[
                          const SizedBox(width: 10),
                          GlassIconButton(
                            icon: Icons.list_rounded,
                            label: 'Channels (C)',
                            size: 40,
                            onTap: _toggleList,
                          ),
                        ],
                      ])),
                    ),
                  ),
                ),
                // Bottom: EPG / seek, transport, volume, fullscreen.
                _fade(
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(phone ? 12 : 24, compactEpg ? 12 : 50, phone ? 12 : 24, (compactEpg ? 6 : 18) + MediaQuery.paddingOf(context).bottom),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0xE6000000), Color(0x00000000)],
                        ),
                      ),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        if (_item.live) _EpgStrip(future: _epg, compact: compactEpg),
                        if (!_item.live) SeekBar(position: _position, duration: _duration, onSeek: (p) {
                          if (_useWindowsVlc) {
                            unawaited(_vlcPlayer.seekTo(p));
                          } else {
                            unawaited(_player.seek(p));
                          }
                        }),
                        const SizedBox(height: 6),
                        Row(children: [
                          if (widget.items.length > 1)
                            IconButton(tooltip: 'Previous channel (↑)', onPressed: () => _zap(-1), icon: const MannyIcon.data(icon: Icons.skip_previous_rounded)),
                          // with a D-pad, the controls start here when they come up
                          DpadStart(
                            child: IconButton(
                              tooltip: _playing ? 'Pause' : 'Play',
                              iconSize: 34,
                              onPressed: _toggle,
                              icon: MannyIcon.data(icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                            ),
                          ),
                          if (widget.items.length > 1)
                            IconButton(tooltip: 'Next channel (↓)', onPressed: () => _zap(1), icon: const MannyIcon.data(icon: Icons.skip_next_rounded)),
                          const SizedBox(width: 8),
                          // (on a TV the remote sets the volume)
                          if (playersHaveVolume)
                          IconButton(
                            tooltip: 'Mute (M)',
                            onPressed: _mute,
                            icon: MannyIcon.data(icon: 
                              _volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                              color: volumeBoosted(_volume) ? VyseColors.accent : null, // (boosted)
                            ),
                          ),
                          if (!phone && playersHaveVolume)
                            SizedBox(
                              width: 120,
                              child: SliderTheme(
                                data: SliderThemeData(
                                  trackHeight: 3,
                                  activeTrackColor: Colors.white,
                                  inactiveTrackColor: Colors.white.withValues(alpha: .2),
                                  thumbColor: Colors.white,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                                ),
                                // a mouse's slider; a D-pad passes it over (Mute is beside it)
                                child: ExcludeFocus(
                                  excluding: InputModeTracker.isKeyboardMode(context),
                                  child: VolumeSlider(volume: _volume, max: _volumeTop, onChanged: _setVolume),
                                ),
                              ),
                            ),
                          const Spacer(),
                          PictureShapeButton(shape: _shape, onTap: _nextShape),
                          const SizedBox(width: 8),
                          if (isDesktopNative)
                            IconButton(
                              tooltip: 'Full screen (F)',
                              onPressed: _toggleFullscreen,
                              icon: MannyIcon.data(icon: _fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded),
                            ),
                        ]),
                      ]),
                    ),
                  ),
                ),
                // Channel list for zapping.
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  top: top + 70,
                  bottom: 110,
                  right: _list ? 16 : -360,
                  width: phone ? 280 : 340,
                  // shut to focus while it is off screen; a region while it is open
                  // (moving or scrolling in it keeps it, and the controls, up)
                  child: Listener(
                    onPointerSignal: (_) => _poke(),
                    onPointerDown: (_) => _poke(),
                    child: Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: (_, _) {
                        if (_list) _poke();
                        return KeyEventResult.ignored;
                      },
                      child: ExcludeFocus(excluding: !_list, child: DpadRegion(node: _listRegion, child: _channelList())),
                    ),
                  ),
                ),
                if (isDesktopNative && !_fullscreen)
                  Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fade(Widget child) => IgnorePointer(
        ignoring: !_chrome,
        // hidden controls are shut to focus as well as to the pointer
        child: ExcludeFocus(
          excluding: !_chrome,
          child: AnimatedOpacity(opacity: _chrome ? 1 : 0, duration: Duration(milliseconds: _chrome ? 110 : 280), child: RepaintBoundary(child: child)),
        ),
      );

  Widget _errorCard() => Glass(
        radius: 18,
        opacity: .8,
        padding: const EdgeInsets.all(22),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const MannyIcon.data(icon: Icons.signal_wifi_connected_no_internet_4_rounded, size: 32, color: VyseColors.alert),
          const SizedBox(height: 10),
          const Text("This stream isn't playing", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text('The source may be offline or busy.', style: TextStyle(fontSize: 12.5, color: VyseDark.textDim)),
          const SizedBox(height: 14),
          Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(onPressed: _open, child: const Text('Retry')),
            if (widget.items.length > 1) TextButton(onPressed: () => _zap(1), child: const Text('Next channel')),
          ]),
        ]),
      );

  Widget _channelList() => Glass(
        radius: 18,
        opacity: .82,
        child: ListView.builder(
          padding: const EdgeInsets.all(8),
          itemCount: widget.items.length,
          itemBuilder: (context, i) {
            final it = widget.items[i];
            final current = i == _index;
            return Pressable(
              autofocus: current, // with a D-pad the list opens on the channel that is on
              onTap: () => _switchTo(i),
              builder: (context, hovered, _) => Container(
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: current ? VyseColors.accent.withValues(alpha: .16) : Colors.white.withValues(alpha: hovered ? .07 : 0),
                ),
                child: Row(children: [
                  SizedBox(width: 40, height: 28, child: NetImage(url: it.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 40))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(it.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                          color: current ? VyseColors.accent : VyseDark.text,
                        )),
                  ),
                ]),
              ),
            );
          },
        ),
      );
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: const Color(0xFFE5383B), borderRadius: BorderRadius.circular(5)),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          MannyIcon.data(icon: Icons.circle, size: 7, color: Colors.white),
          SizedBox(width: 5),
          Text('LIVE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: .6, color: Colors.white)),
        ]),
      );
}

/// Now / next from the EPG, with a progress bar through the current programme.
class _EpgStrip extends StatelessWidget {
  const _EpgStrip({required this.future, this.compact = false});
  final Future<List<EpgEntry>>? future;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (future == null) return _empty('No programme guide for this channel');
    return FutureBuilder<List<EpgEntry>>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return _empty('Loading programme guide…', loading: true);
        }
        final now = DateTime.now();
        final list = snap.data ?? const <EpgEntry>[];
        final i = list.indexWhere((e) => !e.start.isAfter(now) && e.stop.isAfter(now));
        if (i < 0) return _empty('No current programme information');
        final cur = list[i];
        final next = i + 1 < list.length ? list[i + 1] : null;
        final span = cur.stop.difference(cur.start).inSeconds;
        final f = span <= 0 ? 0.0 : (now.difference(cur.start).inSeconds / span).clamp(0.0, 1.0);
        String hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
        return Padding(
          padding: EdgeInsets.only(bottom: compact ? 2 : 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('NOW  ', style: TextStyle(fontSize: compact ? 9 : 10.5, fontWeight: FontWeight.w900, color: VyseColors.accent, letterSpacing: .6)),
              Expanded(child: Text(cur.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: compact ? 11 : 14, fontWeight: FontWeight.w700))),
              Text('${hm(cur.start)} – ${hm(cur.stop)}', style: TextStyle(fontSize: compact ? 9 : 12, color: VyseDark.textDim)),
            ]),
            SizedBox(height: compact ? 3 : 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(value: f, minHeight: compact ? 2 : 3, backgroundColor: Colors.white.withValues(alpha: .15), color: VyseColors.accent),
            ),
            if (next != null) ...[
              SizedBox(height: compact ? 3 : 6),
              Text('Next  ${hm(next.start)}  ${next.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: compact ? 9 : 12, color: VyseDark.textDim)),
            ],
          ]),
        );
      },
    );
  }

  Widget _empty(String label, {bool loading = false}) => Padding(
        padding: EdgeInsets.only(bottom: compact ? 2 : 8),
        child: Row(children: [
          MannyIcon.data(icon: loading ? Icons.schedule_rounded : Icons.live_tv_rounded, size: compact ? 12 : 15, color: VyseDark.textDim),
          SizedBox(width: compact ? 5 : 8),
          Text(label, style: TextStyle(fontSize: compact ? 10 : 12, color: VyseDark.textDim)),
        ]),
      );
}
