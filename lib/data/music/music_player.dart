import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import '../../core/logs/music_log.dart';
import '../../mpv/mpv.dart';

import '../../models/music/music_track.dart';
import '../../services/music/music_service.dart';
import '../app_settings.dart';
import '../playback/audio_focus.dart';
import 'music_downloads.dart';
import 'music_library.dart';
import 'yt_audio.dart';
import 'yt_music.dart';

enum LoopMode { off, all, one }

/// The app-wide music queue and player. Listen for queue / play state; [position] ticks separately
/// so the whole UI doesn't rebuild several times a second.
/// A song's address, and the client name it must be fetched with when the lookup gives one.
typedef MusicAddress = ({String url, String? userAgent});

class MusicPlayer extends ChangeNotifier {
  MusicPlayer._() {
    _made = true;
    _player.streams.playing.listen((v) {
      playing = v;
      notifyListeners();
    });
    _player.streams.buffering.listen((v) {
      buffering = v;
      notifyListeners();
    });
    _player.streams.position.listen((p) {
      position.value = p;
      // half a minute of the song playing well since it was mended: it gets its two tries back
      // (Metrolist's rule: a failure that far on is a new one, not the same one again)
      if (_retries > 0 && p - _mendedAt > const Duration(seconds: 30)) _retries = 0;
      if (_started && p > _watchPosition + const Duration(milliseconds: 350)) {
        _watchPosition = p;
        _bufferingStallChecks = 0;
        _armProgressWatchdog(_generation);
      }
      // a while into a song: the next one is looked up now, so it starts at once
      if (_started && p > const Duration(seconds: 15) && _aheadFor != _generation) {
        _aheadFor = _generation;
        _lookAhead();
      }
      if (MusicLog.enabled && !_logSound && p > const Duration(milliseconds: 400)) {
        _logSound = true;
        MusicLog.line('  sound   after ${_logClock.elapsedMilliseconds}ms');
      }
    });
    _player.streams.duration.listen((d) {
      if (d > Duration.zero) duration.value = d;
    });
    _player.streams.completed.listen((done) {
      if (!done) return;
      _loadTimeout?.cancel();
      _progressTimeout?.cancel();
      _awaitingLoad = false;
      final at = position.value, len = duration.value;
      MusicLog.line('  ended   at ${fmtClock(at)} of ${fmtClock(len)}');
      // "over" with a good part of the song unplayed: the connection was cut, not the song
      if (_started && len > const Duration(seconds: 30) && len - at > const Duration(seconds: 12) && at < len * .9) {
        _trouble('it stopped at ${fmtClock(at)} of ${fmtClock(len)}', ended: true);
      } else {
        _onCompleted();
      }
    });
    // Generic MPV errors include harmless property/platform notices. Log them, but do not
    // restart a song unless a media-specific failure event identifies the active source.
    _player.streams.error.listen((e) {
      MusicLog.line('  mpv     non-fatal error: ${MusicLog.clip(e.message, 220)}${e.cause == null ? '' : ' (${MusicLog.clip('${e.cause}', 120)})'}');
    });
    _player.streams.sourceStarted.listen((event) {
      // Source ids are lifetime-unique. The stream preserves the backend's source-start order;
      // the latest start event becomes the only source whose failure can affect this track.
      if (_activeSourceId == event.sourceId) return;
      _activeSourceId = event.sourceId;
      MusicLog.line('  source  started id=${event.sourceId} generation=$_generation');
    });
    _player.streams.sourceReady.listen((event) {
      if (event.sourceId != _activeSourceId) return;
      _markSourceReady(_generation);
    });
    _player.streams.sourceFailed.listen((event) {
      if (event.sourceId != _activeSourceId) return;
      MusicLog.line('  ERROR   active source failed id=${event.sourceId}');
      _handleMediaFailure('The audio stream failed while loading or playing.');
    });
    // Backends without source identities still report a load failure. On MPV, prefer the
    // source-qualified event above to avoid attributing an old failure to a new song.
    _player.streams.fileLoadFailed.listen((_) {
      // PlayerBase filters end-file events against its active source before publishing this.
      // sourceFailed is also listened to below, and the generation guard deduplicates both.
      if (_awaitingLoad || _started) {
        MusicLog.line('  ERROR   active media load/playback failure generation=$_generation source=$_activeSourceId');
        _handleMediaFailure('The audio source could not be loaded or continued playing.');
      }
    });
    _player.streams.fileLoaded.listen((_) {
      if (!_awaitingLoad) return;
      _markSourceReady(_generation);
    });
    if (MusicLog.enabled) {
      MusicLog.line('──────── MannyPlay music diagnostics started ────────');
      // MPV/FFmpeg warnings are useful when a URL is refused or its format is unsupported.
      _player.streams.log.listen((l) {
        if (l.level.index <= PlayerLogLevel.warn.index || l.prefix == 'ffmpeg' || l.prefix == 'cplayer' || l.prefix.startsWith('stream')) {
          MusicLog.line('  mpv     ${l.level.name} [${l.prefix}] ${MusicLog.clip(l.text)}');
        }
      });
    }
  }

  // The trouble log (core/music_log.dart): a clock from the moment a song is asked for, and
  // whether its sound has been noted yet.
  final _logClock = Stopwatch();
  bool _logSound = true;
  bool _logLevelSet = false;

  // ── keeping a song going (see [_trouble] and [_giveUp]) ──

  /// Whether the song on now got as far as its address answering.
  bool _started = false;

  /// Fresh addresses asked for the song on now after it broke.
  int _retries = 0;

  /// Where in the song it was last mended (see [_retries]).
  Duration _mendedAt = Duration.zero;

  /// Songs in a row that would not start. At three the queue stops, rather than asking for
  /// every song left in it: a burst of look-ups is what makes YouTube refuse a device.
  int _failStreak = 0;

  /// You paused it (or something that took the sound did): a break is then mended when play is
  /// pressed, not behind your back.
  bool _userPaused = false;

  /// The address on now is known dead, or past [_expires]: play asks for a fresh one.
  bool _stale = false;

  /// When the address on now stops being served (YouTube's last about six hours).
  DateTime? _expires;
  DateTime _lastAsk = DateTime.fromMillisecondsSinceEpoch(0);

  Timer? _loadTimeout;
  Timer? _progressTimeout;
  bool _awaitingLoad = false;
  int? _activeSourceId;
  int? _failureHandledGeneration;
  Duration _watchPosition = Duration.zero;
  int _bufferingStallChecks = 0;

  bool get _addressDead => _stale || (_expires != null && DateTime.now().isAfter(_expires!.subtract(const Duration(minutes: 1))));

  static DateTime? _expiryOf(String url) {
    final s = int.tryParse(Uri.tryParse(url)?.queryParameters['expire'] ?? '');
    return s == null ? null : DateTime.fromMillisecondsSinceEpoch(s * 1000);
  }

  static final instance = MusicPlayer._();
  static bool _made = false;

  /// Stops the music, if any was ever started (another profile is taking over).
  static Future<void> stopIfAny() async {
    if (_made) await instance.stop();
  }

  final _player = Player.audio();
  final position = ValueNotifier(Duration.zero);
  final duration = ValueNotifier(Duration.zero);

  List<MusicTrack> queue = [];
  List<MusicTrack> _original = [];
  int index = -1;
  bool playing = false;
  bool buffering = false;
  bool resolving = false;
  bool shuffle = false;
  LoopMode repeat = LoopMode.off;
  double volume = 100;
  String? error;
  int _generation = 0;
  final _lyrics = <String, Future<LyricsData>>{};

  /// Songs that joined the queue on their own (autoplay, radio), not picked by you.
  final autoIds = <String>{};
  bool _extending = false;

  Timer? _sleepTimer;
  DateTime? sleepAt;

  /// Stops music after the selected interval, even after the full player is closed.
  void setSleep(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (duration == null || duration <= Duration.zero) {
      sleepAt = null;
    } else {
      sleepAt = DateTime.now().add(duration);
      _sleepTimer = Timer(duration, () {
        sleepAt = null;
        _sleepTimer = null;
        pause();
        notifyListeners();
      });
    }
    notifyListeners();
  }

  /// In someone else's listening party, your controls go here first (true: dealt with), so the
  /// mini player and the full player act for the room instead of drifting away from it.
  bool Function(String action, Duration? at)? partyGate;
  bool _gated(String action, [Duration? at]) => partyGate?.call(action, at) ?? false;

  MusicTrack? get current => index >= 0 && index < queue.length ? queue[index] : null;
  bool get hasNext => index < queue.length - 1 || repeat == LoopMode.all;
  List<MusicTrack> get upNext => index < 0 ? const [] : queue.sublist(index + 1);

  Future<LyricsData> lyricsFor(MusicTrack t) => _lyrics.putIfAbsent(t.id, () => MusicService.instance.fetchLyrics(t));

  /// Replaces the queue with [tracks] and starts at [start].
  Future<void> playQueue(List<MusicTrack> tracks, {int start = 0, bool shuffled = false, Duration? at}) async {
    if (tracks.isEmpty) return;
    _gated('own');
    _failStreak = 0;
    _ahead.clear();
    autoIds.clear();
    _original = [...tracks];
    queue = [...tracks];
    index = start.clamp(0, tracks.length - 1);
    shuffle = shuffled;
    if (shuffled) _shuffleRest(fromStart: true);
    await _playCurrent(resume: at != null && at > Duration.zero ? at : null);
  }

  /// Plays [t] now, keeping the rest of the queue after it.
  Future<void> playNow(MusicTrack t) async {
    if (queue.isEmpty) return playQueue([t]);
    queue.insert(index + 1, t);
    _original.add(t);
    index++;
    _failStreak = 0;
    await _playCurrent();
  }

  void addNext(MusicTrack t) {
    if (queue.isEmpty) {
      playQueue([t]);
      return;
    }
    queue.insert(index + 1, t);
    _original.add(t);
    notifyListeners();
  }

  void addToQueue(MusicTrack t) {
    if (queue.isEmpty) {
      playQueue([t]);
      return;
    }
    queue.add(t);
    _original.add(t);
    notifyListeners();
  }

  void removeAt(int i) {
    if (i == index || i < 0 || i >= queue.length) return;
    final t = queue.removeAt(i);
    _original.remove(t);
    if (i < index) index--;
    notifyListeners();
  }

  /// [to] is the final position, already adjusted for the removal (ReorderableListView.onReorderItem).
  void reorder(int from, int to) {
    if (from <= index || to <= index || to >= queue.length) return;
    queue.insert(to, queue.removeAt(from));
    notifyListeners();
  }

  Future<void> jumpTo(int i) async {
    if (i < 0 || i >= queue.length || _gated('skip')) return;
    index = i;
    _failStreak = 0;
    await _playCurrent();
  }

  /// [auto]: the player moving on by itself past a song that wouldn't play (it keeps count).
  Future<void> next({bool auto = false}) async {
    if (queue.isEmpty || _gated('skip')) return;
    if (!auto) _failStreak = 0;
    if (index < queue.length - 1) {
      index++;
    } else if (repeat == LoopMode.all) {
      index = 0;
    } else {
      return;
    }
    await _playCurrent();
  }

  Future<void> previous() async {
    if (_gated('skip')) return;
    if (position.value > const Duration(seconds: 3) || index <= 0) {
      await _player.seek(Duration.zero);
      return;
    }
    index--;
    _failStreak = 0;
    await _playCurrent();
  }

  Future<void> toggle() async {
    if (_gated('toggle') || current == null) return;
    if (!playing) {
      AudioFocus.claim(this, pause);
      // paused past the life of its address, or it broke while paused: a fresh one, same second
      if (_addressDead && !resolving) {
        _retries = 0;
        return _playCurrent(resume: position.value, again: true);
      }
    }
    _userPaused = playing;
    if (_userPaused) {
      _loadTimeout?.cancel();
      _progressTimeout?.cancel();
    }
    await _player.playOrPause();
    if (!_userPaused) {
      if (_awaitingLoad) _armLoadWatchdog(_generation);
      _watchPosition = position.value;
      _armProgressWatchdog(_generation);
    }
  }

  void pause() {
    _userPaused = true;
    _loadTimeout?.cancel();
    _progressTimeout?.cancel();
    _player.pause();
  }

  Future<void> seek(Duration d) async {
    if (!_gated('seek', d)) await _player.seek(d);
  }

  // The party itself, past the gate.

  /// Opens the room's song on its own.
  Future<void> partyOpen(MusicTrack t) async {
    _original = [t];
    queue = [t];
    index = 0;
    _failStreak = 0;
    await _playCurrent();
  }

  Future<void> partyPlay() async {
    AudioFocus.claim(this, pause);
    if (_addressDead && current != null && !resolving) {
      _retries = 0;
      return _playCurrent(resume: position.value, again: true);
    }
    _userPaused = false;
    await _player.play();
    if (_awaitingLoad) _armLoadWatchdog(_generation);
    _watchPosition = position.value;
    _armProgressWatchdog(_generation);
  }

  Future<void> partyPause() {
    _userPaused = true;
    _loadTimeout?.cancel();
    _progressTimeout?.cancel();
    return _player.pause();
  }
  Future<void> partySeek(Duration d) => _player.seek(d);
  Future<void> partyRate(double rate) => _player.setRate(rate);

  Future<void> setVolume(double v) async {
    volume = v.clamp(0, 100);
    notifyListeners();
    await _player.setVolume(volume);
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    if (shuffle) {
      _shuffleRest();
    } else {
      final t = current;
      queue = [..._original];
      index = t == null ? -1 : queue.indexOf(t);
    }
    notifyListeners();
  }

  void cycleRepeat() {
    repeat = LoopMode.values[(repeat.index + 1) % LoopMode.values.length];
    notifyListeners();
  }

  /// Plays [t], then songs like it (YouTube Music's radio for it).
  Future<void> startRadio(MusicTrack t) async {
    await playQueue([t]);
    await _extend(force: true);
  }

  /// Plays a YouTube Music playlist's songs as a radio would (an artist's Shuffle or Radio).
  Future<void> playWatchPlaylist(String playlistId) async {
    try {
      final items = await YtMusic.instance.watchPlaylist(playlistId);
      final tracks = ytTracks(items);
      if (tracks.isNotEmpty) await playQueue(tracks);
    } catch (_) {}
  }

  /// Near the end of the queue, with Autoplay on: more songs like the last one.
  Future<void> _extend({bool force = false}) async {
    final last = queue.isEmpty ? null : queue.last;
    if (last == null || _extending || partyGate != null) return;
    if (!force && (!AppSettings.musicAutoplay.value || repeat != LoopMode.off || index < queue.length - 2)) return;
    _extending = true;
    try {
      final have = {for (final t in queue) t.id};
      final more = [for (final t in ytTracks(await YtMusic.instance.radio(last.id))) if (have.add(t.id)) t].take(25).toList();
      if (more.isEmpty || queue.isEmpty) return;
      queue.addAll(more);
      _original.addAll(more);
      autoIds.addAll(more.map((t) => t.id));
      notifyListeners();
    } catch (_) {
    } finally {
      _extending = false;
    }
  }

  /// Stops and clears everything (the mini player's close button).
  Future<void> stop() async {
    if (_gated('stop')) return;
    await partyStop();
  }

  Future<void> partyStop() async {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    sleepAt = null;
    _generation++;
    _loadTimeout?.cancel();
    _progressTimeout?.cancel();
    _loadTimeout = null;
    _progressTimeout = null;
    _awaitingLoad = false;
    _activeSourceId = null;
    _ahead.clear();
    await _player.stop();
    queue = [];
    _original = [];
    autoIds.clear();
    index = -1;
    AudioFocus.release(this);
    notifyListeners();
  }

  /// Shuffles what comes after the song that is playing, which stays where it is. [fromStart]
  /// (a playlist's Shuffle button: nothing of it is playing yet): every song is shuffled, the
  /// first one too. It used to keep the list's first song first, so Shuffle always opened with
  /// the same song (a listener, 2026-12-12).
  void _shuffleRest({bool fromStart = false}) {
    if (fromStart) {
      queue = [...queue]..shuffle(math.Random());
      index = queue.isEmpty ? -1 : 0;
      return;
    }
    final t = current;
    final rest = [...queue]..remove(t);
    rest.shuffle(math.Random());
    queue = [?t, ...rest];
    index = t == null ? -1 : 0;
  }

  void _onCompleted() {
    if (resolving) return;
    if (repeat == LoopMode.one) {
      _player.seek(Duration.zero).then((_) => _player.play()).then((_) {
        _watchPosition = position.value;
        _armProgressWatchdog(_generation);
      });
    } else if (hasNext) {
      next();
    } else if (AppSettings.musicAutoplay.value && partyGate == null) {
      _extend(force: true).then((_) {
        if (index < queue.length - 1) next();
      });
    }
  }

  /// The stream lookup with anything it prints on the way copied into the trouble log.
  Future<MusicStreamResult?> _loggedLookup(MusicTrack t, {bool fresh = false}) => runZoned(
        () => MusicService.instance.getAudioStream(t, fresh: fresh),
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, text) {
            MusicLog.line('  said    ${MusicLog.clip(text, 400)}');
            parent.print(zone, text);
          },
        ),
      );

  /// Tests: answers in place of YouTube's (nothing is asked of the network).
  @visibleForTesting
  static Future<MusicAddress?> Function(MusicTrack t)? debugLookup;

  /// Every lookup asked, for tests to count.
  @visibleForTesting
  static int debugAsked = 0;

  /// Tests: answers in place of VyseTV's own lookup (yt_audio.dart); null leaves it out.
  @visibleForTesting
  static Future<MusicAddress?> Function(MusicTrack t, {required bool fresh})? debugOwnLookup;

  /// One question to the lookup: [t]'s address, or null when it found none. VyseTV's own lookup
  /// first (yt_audio.dart: a plain request, AAC on Samsung's and LG's players, a second or less),
  /// then the one before it for what that found nothing for. A bot check from the first ends it
  /// there: no other client is asked to get past one. [fresh]: never from what was kept.
  Future<MusicAddress?> _ask(MusicTrack t, {bool fresh = false}) async {
    debugAsked++;
    final hook = debugLookup;
    if (hook != null) return hook(t);
    final own = debugOwnLookup;
    try {
      if (own != null) {
        final r = await own(t, fresh: fresh);
        if (r != null) return r;
      } else {
        final r = await YtAudio.instance.find(t.id, fresh: fresh);
        if (r != null) {
          MusicLog.line('  own     ${r.client} itag ${r.itag} ${r.mimeType.split(';').first}');
          return (url: r.url, userAgent: r.userAgent);
        }
        MusicLog.line('  own     found nothing: asking the other lookup');
      }
    } on YtBotCheck catch (e) {
      MusicLog.line('  own     BOT CHECK: ${MusicLog.clip(e.reason, 200)}');
      rethrow;
    } catch (e) {
      MusicLog.line('  own     failed: ${MusicLog.clip('$e', 200)}');
    }
    if (own != null) return null; // (a test's own lookup stands for both)
    final r = await (MusicLog.enabled ? _loggedLookup(t, fresh: fresh) : MusicService.instance.getAudioStream(t, fresh: fresh));
    return r == null ? null : (url: r.url, userAgent: r.userAgent);
  }

  /// The address for [t]. The lookup gets twenty seconds, and one more go a moment later if it
  /// failed or found nothing. Its misses are mostly its own time-outs ("candidate … timed out"):
  /// on 23 Nov 2026, 2 of 34 songs came back with nothing, and both answered when asked again.
  /// Never more than twice: a burst of look-ups is what makes YouTube refuse a device. A song
  /// looked up while the one before it played ([_lookAhead]) is answered from that.
  Future<MusicAddress?> _lookup(MusicTrack t, int gen, {bool fresh = false}) async {
    final ahead = _ahead.remove(t.id);
    if (ahead != null && !fresh) {
      final r = await ahead;
      final ends = r == null ? null : _expiryOf(r.url);
      if (r != null && (ends == null || DateTime.now().isBefore(ends.subtract(const Duration(minutes: 5))))) {
        MusicLog.line('  lookup  found while the song before played');
        return r;
      }
    }
    for (var attempt = 1; ; attempt++) {
      Object? failure;
      StackTrace? trace;
      try {
        final r = await _ask(t, fresh: fresh).timeout(const Duration(seconds: 20));
        if (r != null) return r;
        MusicLog.line('  lookup  try $attempt found nothing at ${_logClock.elapsedMilliseconds}ms');
      } on YtBotCheck {
        // (not asked again a moment later: that is what makes YouTube refuse a device for longer)
        return null;
      } catch (e, st) {
        failure = e;
        trace = st;
        MusicLog.line('  lookup  try $attempt failed at ${_logClock.elapsedMilliseconds}ms: ${MusicLog.clip('$e', 300)}');
      }
      if (attempt == 2 || gen != _generation) {
        if (failure != null) Error.throwWithStackTrace(failure, trace!);
        return null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (gen != _generation) {
        if (failure != null) Error.throwWithStackTrace(failure, trace!);
        return null;
      }
    }
  }

  /// Songs looked up ahead: the one after the song on now, found while it plays.
  final _ahead = <String, Future<MusicAddress?>>{};

  /// Tests: looks the next song up now, as fifteen seconds into a song does.
  @visibleForTesting
  void debugLookAhead() => _lookAhead();

  /// The song [_lookAhead] last ran for (its [_generation]).
  int _aheadFor = -1;

  /// Looks the next song up while this one plays: it then starts at once (the lookup keeps what
  /// it found), and a miss is asked again before anyone is waiting for it. Only a while into a
  /// song, so skipping through a queue looks nothing up ahead.
  void _lookAhead() {
    if (index + 1 >= queue.length) return;
    final next = queue[index + 1];
    if (_ahead.containsKey(next.id)) return;
    _ahead
      ..clear()
      ..[next.id] = () async {
        for (var attempt = 1; attempt <= 2; attempt++) {
          try {
            final r = await _ask(next).timeout(const Duration(seconds: 20));
            if (r != null) return r;
          } on YtBotCheck {
            return null; // (not asked again: see [_lookup])
          } catch (_) {}
          if (attempt == 1) await Future<void>.delayed(const Duration(seconds: 2));
        }
        return null;
      }();
  }

  void _markSourceReady(int gen) {
    if (gen != _generation || !_openCalled || _started) return;
    _loadTimeout?.cancel();
    _loadTimeout = null;
    _awaitingLoad = false;
    _started = true;
    _failStreak = 0;
    _watchPosition = position.value;
    _bufferingStallChecks = 0;
    MusicLog.line('  loaded  after ${_logClock.elapsedMilliseconds}ms');
    _armProgressWatchdog(gen);
  }

  void _armLoadWatchdog(int gen) {
    _loadTimeout?.cancel();
    _awaitingLoad = true;
    _loadTimeout = Timer(const Duration(seconds: 30), () {
      if (gen != _generation || !_awaitingLoad || _userPaused) return;
      MusicLog.line('  TIMEOUT source did not become ready in 30s');
      _handleMediaFailure('The audio source did not finish loading in time.');
    });
  }

  void _armProgressWatchdog(int gen) {
    _progressTimeout?.cancel();
    if (!_started || _userPaused) return;
    _progressTimeout = Timer(const Duration(seconds: 18), () {
      if (gen != _generation || !_started || _userPaused) return;
      if (position.value > _watchPosition + const Duration(milliseconds: 350)) {
        _watchPosition = position.value;
        _bufferingStallChecks = 0;
        _armProgressWatchdog(gen);
        return;
      }
      if (buffering && _bufferingStallChecks < 3) {
        _bufferingStallChecks++;
        MusicLog.line('  STALL   still buffering (check $_bufferingStallChecks/3)');
        _armProgressWatchdog(gen);
        return;
      }
      MusicLog.line('  STALL   no playback progress for 18s at ${fmtClock(position.value)}');
      _handleMediaFailure('Audio loaded, but playback stopped making progress.');
    });
  }

  void _handleMediaFailure(String why) {
    final gen = _generation;
    if (_failureHandledGeneration == gen) return;
    _failureHandledGeneration = gen;
    _loadTimeout?.cancel();
    _loadTimeout = null;
    _progressTimeout?.cancel();
    _progressTimeout = null;
    _awaitingLoad = false;
    MusicLog.line('  FAILURE generation=$gen source=$_activeSourceId: ${MusicLog.clip(why, 240)}');
    debugPrint('[MusicPlayer] generation=$gen source=$_activeSourceId: ${MusicLog.clip(why, 240)}');
    _trouble(why);
  }

  /// The song on now broke: mpv gave up on its address (refused, expired after its six hours,
  /// or tied to a connection that has since changed), or it "ended" well short of its length.
  /// A fresh address is asked for and the song carries on from the same second: twice for a
  /// song that had started, once for one that never did. After that it's given up.
  void _trouble(String why, {bool ended = false}) {
    final t = current;
    if (t == null) return;
    _loadTimeout?.cancel();
    _loadTimeout = null;
    _progressTimeout?.cancel();
    _progressTimeout = null;
    _awaitingLoad = false;
    if (resolving) {
      // the new address failed before its open even returned: dealt with once it has
      if (_openCalled) _pendingTrouble = why;
      return;
    }
    MusicLog.line('  BROKE   ${t.id}: $why  (started=$_started tries=$_retries paused=$_userPaused)');
    if (_userPaused) {
      _stale = true; // mended when play is pressed
      return;
    }
    // (what was found for it is dead: the next ask is a fresh one)
    YtAudio.instance.forget(t.id);
    if (_retries < (_started ? 2 : 1)) {
      _retries++;
      _mendedAt = position.value;
      unawaited(_playCurrent(resume: _started ? position.value : null, again: true));
    } else if (ended) {
      _onCompleted(); // it really does end there
    } else {
      _giveUp(t, _generation, reason: why);
    }
  }

  /// [t] won't play. On to the next song, unless the last few wouldn't either: then it isn't
  /// the songs (no connection, or YouTube refusing this device for now), and the queue stops
  /// there instead of running through everything left in it.
  void _giveUp(MusicTrack t, int gen, {String? reason}) {
    _failStreak++;
    final detail = (reason ?? '').toLowerCase();
    if (_failStreak >= 3) {
      error = "The last $_failStreak songs couldn't start. Check your internet connection, then try again in a few minutes.";
    } else {
      if (detail.contains('no stream') || detail.contains('found nothing')) {
        error = "Couldn't find a playable audio source for ${t.title}. Try another version or check your connection.";
      } else if (detail.contains('timeout') || detail.contains('finish loading') || detail.contains('progress')) {
        error = "Playback of ${t.title} timed out or stalled. Please try again.";
      } else {
        error = "Couldn't start ${t.title}. Its audio source may have expired or been temporarily refused. Please try again.";
      }
      if (index < queue.length - 1) {
        // A little longer each time; never skip repeatedly when the whole connection is down.
        unawaited(Future<void>.delayed(Duration(milliseconds: 800 * _failStreak), () {
          if (gen == _generation) next(auto: true);
        }));
      }
    }
    MusicLog.line('  GAVE UP ${t.id}  (in a row: $_failStreak${_failStreak >= 3 ? ', the queue stops here' : ''})');
    notifyListeners();
  }

  bool _openCalled = false;
  String? _pendingTrouble;

  /// Starts the song the queue is on. [again]: the same song once more after it broke (the
  /// count of tries is kept); with [resume], from that second instead of the top.
  Future<void> _playCurrent({Duration? resume, bool again = false}) async {
    final t = current;
    if (t == null) return;
    final gen = ++_generation;
    _loadTimeout?.cancel();
    _progressTimeout?.cancel();
    _loadTimeout = null;
    _progressTimeout = null;
    _awaitingLoad = false;
    _activeSourceId = null;
    _failureHandledGeneration = null;
    _bufferingStallChecks = 0;
    AudioFocus.claim(this, pause);
    error = null;
    resolving = true;
    _started = false;
    _stale = false;
    _userPaused = false;
    _openCalled = false;
    _pendingTrouble = null;
    if (!again) _retries = 0;
    if (resume == null) {
      position.value = Duration.zero;
      duration.value = Duration(seconds: t.durationSeconds);
    }
    _watchPosition = resume ?? Duration.zero;
    notifyListeners();
    final sinceLast = DateTime.now().difference(_lastAsk);
    _lastAsk = DateTime.now();
    if (MusicLog.enabled) {
      _logClock
        ..reset()
        ..start();
      _logSound = true; // nothing to note until the new address is opened
      MusicLog.line('${again ? 'AGAIN ' : 'PLAY  '}  ${t.id}  "${t.title}" by ${t.artist}  ${t.durationSeconds}s  (${index + 1} of ${queue.length})${resume == null ? '' : '  from ${fmtClock(resume)}'}');
      if (!_logLevelSet) {
        _logLevelSet = true;
        unawaited(_player.setLogLevel('info').catchError((Object _) {}));
      }
    }
    var opening = false;
    try {
      await _player.pause();
      // skipping fast through a queue: only the song you stop on is looked up
      if (sinceLast < const Duration(milliseconds: 700)) {
        await Future<void>.delayed(const Duration(milliseconds: 450));
        if (gen != _generation) return;
      }
      final localPath = (!again && debugLookup == null && debugOwnLookup == null)
          ? await MusicDownloads.localPathFor(t.id)
          : null;
      if (gen != _generation) return;
      if (localPath != null) {
        _expires = null;
        _openCalled = true;
        _armLoadWatchdog(gen);
        opening = true;
        MusicLog.line('  offline local track');
        await _player.open(Media(localPath, start: resume)).timeout(const Duration(seconds: 40));
        opening = false;
        if (gen == _generation && !again) {
          MusicLibrary.recordPlay(t);
          unawaited(_extend());
        }
        return;
      }
      final stream = await _lookup(t, gen, fresh: again);
      if (gen != _generation) {
        MusicLog.line('  dropped ${t.id}: another song was picked while this one was looked up');
        return;
      }
      final url = stream?.url ?? t.previewUrl;
      if (MusicLog.enabled) {
        MusicLog.line('  lookup  ${_logClock.elapsedMilliseconds}ms  ${stream == null ? 'NOTHING came back' : MusicLog.url(stream.url)}');
        if (stream == null) MusicLog.line('  preview ${MusicLog.url(t.previewUrl)}');
        if (stream?.userAgent != null) MusicLog.line('  agent   ${MusicLog.clip(stream?.userAgent, 120)}');
      }
      if (url == null || url.isEmpty) throw StateError('No stream for ${t.title}');
      final ua = stream?.userAgent;
      _expires = _expiryOf(url);
      _openCalled = true;
      _armLoadWatchdog(gen);
      opening = true;
      await _player.open(Media(url, headers: ua == null ? null : {'User-Agent': ua}, start: resume)).timeout(const Duration(seconds: 40));
      opening = false;
      if (MusicLog.enabled) {
        MusicLog.line('  opened  ${_logClock.elapsedMilliseconds}ms');
        _logSound = false;
        // no sound ten seconds on: say what the player is doing instead
        unawaited(Future.delayed(const Duration(seconds: 10), () {
          if (gen == _generation && !_logSound) {
            MusicLog.line('  SILENT  ${t.id} ten seconds after opening: playing=$playing buffering=$buffering at ${fmtClock(position.value)}');
          }
        }));
      }
      if (gen == _generation && !again) {
        MusicLibrary.recordPlay(t);
        unawaited(_extend());
      }
    } catch (e, st) {
      if (MusicLog.enabled) {
        MusicLog.line('  FAILED  ${t.id} after ${_logClock.elapsedMilliseconds}ms: ${MusicLog.clip('$e', 400)}');
        for (final l in '$st'.split('\n').take(8)) {
          if (l.trim().isNotEmpty) MusicLog.line('          $l');
        }
      }
      if (gen != _generation) return;
      // A failed open is a recoverable media failure: ask for a fresh address once, then give up.
      if (gen == _generation && _openCalled && opening) {
        _pendingTrouble ??= 'Audio source open failed: ${MusicLog.clip('$e', 180)}';
      } else {
        _pendingTrouble = null;
        _giveUp(t, gen, reason: '$e');
      }
    } finally {
      if (gen == _generation) {
        resolving = false;
        notifyListeners();
        final broke = _pendingTrouble;
        _pendingTrouble = null;
        if (broke != null) _trouble(broke);
      }
    }
  }
}

String fmtClock(Duration d) {
  final s = d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  final ss = sec.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}
