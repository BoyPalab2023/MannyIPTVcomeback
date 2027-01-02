import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/manny_icon.dart';
import '../../core/accent.dart';
import 'package:flutter/services.dart';

import '../../core/compat.dart' show reorderTo;
import '../../core/layout.dart';
import '../../core/platform/platform_detector.dart';
import '../../core/theme.dart';
import '../../core/lean.dart';
import '../../data/music/music_player.dart';
import '../../data/app_settings.dart';
import '../../models/music/music_track.dart';
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_seek.dart';
import '../../dpad/dpad_traversal.dart';
import '../../dpad/focus_navigation_intent.dart' show DirectionalShortcutFocusNode;
import '../../widgets/common.dart';
import '../../widgets/follow_hold.dart';
import '../../widgets/music_widgets.dart';
import '../../widgets/section_chrome.dart';
import 'music_detail_pages.dart';
import 'landscape_cassette_player.dart';
import '../shell/shell.dart' show WindowBar;
import 'music_ui.dart' show LikeButton, showAddToPlaylist;

/// Full-screen player: blurred artwork, big cover, seek bar and transport, with Lyrics and Up next
/// beside it on wide screens (tabs on phones). Space plays / pauses, ← → seek, Esc closes. On a
/// TV it also has Screen off.
class MusicPlayerPage extends StatefulWidget {
  const MusicPlayerPage({super.key});

  /// Whether a full player is on screen (or under something opened from it).
  static bool get isOpen => _MusicPlayerPageState._open > 0;

  @override
  State<MusicPlayerPage> createState() => _MusicPlayerPageState();
}

/// The keys a TV keeps for its own volume: they never wake the screen, and they still reach it.
final _volumeKeys = <LogicalKeyboardKey>{LogicalKeyboardKey.audioVolumeUp, LogicalKeyboardKey.audioVolumeDown, LogicalKeyboardKey.audioVolumeMute};

class _MusicPlayerPageState extends State<MusicPlayerPage> {
  static int _open = 0;
  final _p = MusicPlayer.instance;

  // Screen off (a TV's): the screen goes black while the music plays on, so nothing stays still
  // long enough to burn into the panel (a tester's request). A dim line with the time and the
  // song moves about now and then. Any key, or a touch, brings the page back and does nothing
  // else: Back doesn't leave the page, OK presses nothing, Play doesn't pause. Only the TV's
  // own volume keys go on to the TV, and leave the screen off.
  bool _dark = false;
  late final _darkNode = DirectionalShortcutFocusNode(debugLabel: 'screen off', skipTraversal: true, consumesDirectionalKeys: (_) => false);
  FocusNode? _beforeDark;
  LogicalKeyboardKey? _waking; // the key that brought the page back, until it is let go
  Timer? _darkTick;
  final _random = math.Random();
  Alignment _lineAt = const Alignment(0, .3);

  /// Phone only: 0 artwork, 1 lyrics, 2 queue. Wide screens: 1 lyrics, 2 queue in the side panel.
  int _view = 0;
  int _panel = 1;

  // D-pad. As in the audiobook player: no picture to rest on, so with a D-pad focus goes
  // straight onto the controls (Play first). Left and Right seek five seconds, as always,
  // while a mouse is in charge.
  late final _picture = DpadPicture(
    debugLabel: 'music player',
    controlsAlwaysShown: true,
    ownsKey: (key) => key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void initState() {
    super.initState();
    _open++;
    _picture.attach();
    FocusManager.instance.addEarlyKeyEventHandler(_darkKeys);
  }

  @override
  void dispose() {
    _open--;
    FocusManager.instance.removeEarlyKeyEventHandler(_darkKeys);
    _darkTick?.cancel();
    _darkNode.dispose();
    _picture.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).maybePop();

  void _screenOff() {
    if (_dark) return;
    _beforeDark = FocusManager.instance.primaryFocus;
    _waking = null;
    setState(() => _dark = true);
    // focus waits on the black screen itself (it draws no ring), not on a button hidden under it
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _dark) _darkNode.requestFocus();
    });
    _darkTick = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() => _lineAt = Alignment(_random.nextDouble() * 1.6 - .8, _random.nextDouble() * 1.6 - .8));
    });
  }

  void _wake() {
    if (!_dark) return;
    _darkTick?.cancel();
    _darkTick = null;
    final back = _beforeDark;
    _beforeDark = null;
    // back where you were (on Screen off), else onto the controls
    if (back != null && Dpad.isStop(back)) {
      back.requestFocus();
    } else {
      _picture.node.requestFocus();
    }
    setState(() => _dark = false);
  }

  /// Every key, before anything else sees it, while the screen is off and for the rest of the
  /// press that turns it back on (its repeats and its release).
  KeyEventResult _darkKeys(KeyEvent event) {
    final key = event.logicalKey;
    if (!_dark && _waking == null) return KeyEventResult.ignored;
    if (_volumeKeys.contains(key)) return KeyEventResult.ignored;
    if (_dark) {
      // (only a key going down: the release of the OK that pressed Screen off comes after)
      if (event is KeyDownEvent) {
        _waking = key;
        _wake();
      }
      return KeyEventResult.handled;
    }
    if (key != _waking) return KeyEventResult.ignored;
    // a fresh press of it: its release was lost somewhere, and this one is a press like any other
    if (event is KeyDownEvent) {
      _waking = null;
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent) _waking = null;
    return KeyEventResult.handled;
  }

  Future<void> _chooseSleepTimer() async {
    final selected = await showModalBottomSheet<Duration>(
      context: context,
      backgroundColor: VyseDark.bg,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 18, 20, 8),
            child: Text('Music sleep timer', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          for (final item in <(String, Duration)>[
            ('15 minutes', const Duration(minutes: 15)),
            ('30 minutes', const Duration(minutes: 30)),
            ('45 minutes', const Duration(minutes: 45)),
            ('1 hour', const Duration(hours: 1)),
            ('2 hours', const Duration(hours: 2)),
            ('Turn timer off', Duration.zero),
          ])
            ListTile(
              leading: Icon(item.$2 == Duration.zero ? Icons.timer_off_outlined : Icons.timer_outlined),
              title: Text(item.$1),
              onTap: () => Navigator.pop(context, item.$2),
            ),
          const SizedBox(height: 10),
        ]),
      ),
    );
    if (selected != null) _p.setSleep(selected == Duration.zero ? null : selected);
  }

  void _seekBy(int seconds) {
    final d = _p.position.value + Duration(seconds: seconds);
    _p.seek(d < Duration.zero ? Duration.zero : d);
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final landscapePhone = phone && MediaQuery.orientationOf(context) == Orientation.landscape;
    final cassetteMode = PlatformDetector.isTV() || landscapePhone;
    final top = Layout.windowChrome(context);
    _picture.watchMode(context);
    // (Back with the screen off, however it comes: the screen comes back, the page stays)
    return PopScope(
      canPop: !_dark,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _wake();
      },
      child: CallbackShortcuts(
        bindings: {
          // Back: Escape, a remote's Back, a controller's B. Held, it is still one Back.
          const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.goBack, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.browserBack, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.gameButtonB, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.space): _p.toggle,
          // a remote's media keys, wherever focus is
          const SingleActivator(LogicalKeyboardKey.mediaPlayPause, includeRepeats: false): _p.toggle,
          const SingleActivator(LogicalKeyboardKey.mediaTrackNext, includeRepeats: false): _p.next,
          const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious, includeRepeats: false): _p.previous,
          const SingleActivator(LogicalKeyboardKey.mediaFastForward): () => _seekBy(5),
          const SingleActivator(LogicalKeyboardKey.mediaRewind): () => _seekBy(-5),
          // with focus on the page itself (a mouse in charge) Left and Right seek, as always
          if (_picture.onPicture) ...{
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seekBy(5),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seekBy(-5),
            const SingleActivator(LogicalKeyboardKey.arrowUp, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.arrowDown, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.select, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false): _picture.toControls,
          },
        },
        child: Focus(
          focusNode: _picture.node,
          autofocus: true,
          child: Stack(fit: StackFit.expand, children: [
            // (not drawn at all while the screen is off: on a TV the cover's wash costs a draw)
            Offstage(offstage: _dark, child: _page(phone, top, cassetteMode)),
            if (_dark) _ScreenOff(node: _darkNode, lineAt: _lineAt, onWake: _wake),
          ]),
        ),
      ),
    );
  }

  Widget _page(bool phone, double top, bool cassetteMode) => Scaffold(
        backgroundColor: VyseDark.bg,
        body: ListenableBuilder(
          listenable: _p,
          builder: (context, _) {
            final t = _p.current;
            if (t == null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _close();
              });
              return const SizedBox.shrink();
            }
            return Stack(children: [
              Positioned.fill(child: _Backdrop(url: t.coverUrl)),
              SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(phone ? 20 : 40, top + (phone ? 8 : 16), phone ? 20 : 40, phone ? 16 : 28),
                  child: Column(children: [
                    _topBar(t),
                    SizedBox(height: phone ? 12 : 24),
                    Expanded(child: cassetteMode ? LandscapeCassettePlayer(track: t, onClose: _close) : phone ? _phoneBody(t) : _wideBody(t)),
                  ]),
                ),
              ),
              if (isDesktopNative) Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
            ]);
          },
        ),
      );

  Widget _topBar(MusicTrack t) => DpadRail(onEdge: _picture.toWindowBar, child: Row(children: [
        GlassIconButton(icon: Icons.keyboard_arrow_down_rounded, label: 'Close (Esc)', size: 40, onTap: _close),
        const Spacer(),
        Column(children: [
          const Text('NOW PLAYING', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: VyseDark.textDim)),
          const SizedBox(height: 2),
          Text(t.album, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
        const Spacer(),
        // (in words, not an icon alone: a TV shows no tooltips)
        if (PlatformDetector.isTV()) ...[
          PillButton(icon: Icons.bedtime_rounded, label: 'Screen off', onTap: _screenOff),
          const SizedBox(width: 8),
        ],
        GlassIconButton(
          icon: Icons.timer_outlined,
          label: _p.sleepAt == null ? 'Sleep timer' : 'Sleep timer active',
          size: 40,
          onTap: _chooseSleepTimer,
        ),
        const SizedBox(width: 6),
        GlassIconButton(
          icon: Icons.more_horiz_rounded,
          label: 'More',
          size: 40,
          onTap: () {
            final size = MediaQuery.sizeOf(context);
            showTrackMenu(context, t, Offset(size.width - 60, 80));
          },
        ),
      ]));

  Widget _phoneBody(MusicTrack t) => Column(children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 280),
            child: switch (_view) {
              1 => _LyricsView(key: ValueKey('lyrics/${t.id}'), track: t),
              2 => const _QueueView(key: ValueKey('queue')),
              _ => Center(key: const ValueKey('art'), child: _Cover(track: t)),
            },
          ),
        ),
        const SizedBox(height: 18),
        _Info(track: t),
        const SizedBox(height: 14),
        _Seek(player: _p),
        const SizedBox(height: 8),
        _Transport(player: _p),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          FilterChipPill(label: 'Lyrics', icon: Icons.lyrics_outlined, selected: _view == 1, onTap: () => setState(() => _view = _view == 1 ? 0 : 1)),
          const SizedBox(width: 8),
          FilterChipPill(label: 'Up next', icon: Icons.queue_music_rounded, selected: _view == 2, onTap: () => setState(() => _view = _view == 2 ? 0 : 2)),
        ]),
      ]);

  Widget _wideBody(MusicTrack t) => Row(children: [
        Expanded(
          flex: 5,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: _Cover(track: t)),
                const SizedBox(height: 28),
                _Info(track: t),
                const SizedBox(height: 18),
                _Seek(player: _p),
                const SizedBox(height: 10),
                _Transport(player: _p),
                // (on a TV the remote sets the volume)
                if (playersHaveVolume) ...[
                  const SizedBox(height: 14),
                  _Volume(player: _p),
                ],
              ]),
            ),
          ),
        ),
        const SizedBox(width: 40),
        Expanded(
          flex: 4,
          child: Glass(
            radius: 22,
            opacity: .35,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(children: [
                  FilterChipPill(label: 'Lyrics', icon: Icons.lyrics_outlined, selected: _panel == 1, onTap: () => setState(() => _panel = 1)),
                  const SizedBox(width: 8),
                  FilterChipPill(label: 'Up next', icon: Icons.queue_music_rounded, selected: _panel == 2, onTap: () => setState(() => _panel = 2)),
                ]),
              ),
              Expanded(
                // one list to a D-pad: Right from the player's buttons comes into it
                child: DpadRail(
                  axis: Axis.vertical,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    child: _panel == 1 ? _LyricsView(key: ValueKey('lyrics/${t.id}'), track: t) : const _QueueView(key: ValueKey('queue')),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ]);
}

/// The screen turned off: black, with a dim line (the time, the song) that moves now and then.
/// The page's own key handler wakes it; this holds focus meanwhile and answers a touch.
class _ScreenOff extends StatelessWidget {
  const _ScreenOff({required this.node, required this.lineAt, required this.onWake});
  final FocusNode node;
  final Alignment lineAt;
  final VoidCallback onWake;

  @override
  Widget build(BuildContext context) {
    final p = MusicPlayer.instance;
    final dim = Colors.white.withValues(alpha: .22);
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => onWake(),
      child: Focus(
        focusNode: node,
        // (whatever the page's handler left: the TV's volume goes on to the TV)
        onKeyEvent: (_, event) => _volumeKeys.contains(event.logicalKey) ? KeyEventResult.ignored : KeyEventResult.handled,
        // (a Material of its own for the text: this sits beside the page's Scaffold, not in it)
        child: Material(
          type: MaterialType.transparency,
          child: ColoredBox(
            color: Colors.black,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Align(
                  alignment: lineAt,
                  child: ListenableBuilder(
                    listenable: p,
                    builder: (context, _) {
                      final t = p.current;
                      final time = MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.now(), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
                      return Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(time, style: TextStyle(fontSize: 34, fontWeight: FontWeight.w300, color: dim, fontFeatures: const [FontFeature.tabularFigures()])),
                        if (t != null) ...[
                          const SizedBox(height: 4),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: Text('${t.title}  ·  ${t.artist}',
                                maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: dim)),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Text('Press any key', style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: .14))),
                      ]);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 800),
        child: Stack(key: ValueKey(url), fit: StackFit.expand, children: [
          // Lean (a TV): the cover as a wash of its colours in one draw, not blurred live (ArtWash)
          if (Lean.on)
            ArtWash(url: url, sigma: 70, filter: ArtWash.veil(VyseDark.bg.withValues(alpha: .45)))
          else
            ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 70, sigmaY: 70),
              child: Transform.scale(scale: 1.3, child: Opacity(opacity: .55, child: NetImage(url: url))),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x99121212), Color(0xE6121212)],
              ),
            ),
          ),
        ]),
      );
}

class _Cover extends StatefulWidget {
  const _Cover({required this.track});
  final MusicTrack track;

  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> with SingleTickerProviderStateMixin {
  final _player = MusicPlayer.instance;
  late final AnimationController _reelSpin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  @override
  void initState() {
    super.initState();
    _player.addListener(_syncPlayback);
    _syncPlayback();
  }

  void _syncPlayback() {
    if (_player.playing && !_reelSpin.isAnimating) {
      _reelSpin.repeat();
    } else if (!_player.playing && _reelSpin.isAnimating) {
      _reelSpin.stop();
    }
  }

  @override
  void dispose() {
    _player.removeListener(_syncPlayback);
    _reelSpin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: 16 / 9,
        child: AnimatedBuilder(
          animation: Listenable.merge([_reelSpin, _player.position, _player.duration]),
          builder: (context, _) {
            final totalMs = _player.duration.value.inMilliseconds;
            final progress = totalMs <= 0
                ? 0.0
                : (_player.position.value.inMilliseconds / totalMs).clamp(0.0, 1.0).toDouble();
            return _CassetteDeck(
              track: widget.track,
              spin: _reelSpin.value,
              progress: progress,
            );
          },
        ),
      );
}

/// A proper compact audio cassette. Its body and label stay still in portrait and
/// landscape layouts; only the two tape spools rotate while music is playing.
class _CassetteDeck extends StatelessWidget {
  const _CassetteDeck({required this.track, required this.spin, required this.progress});
  final MusicTrack track;
  final double spin;
  final double progress;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([
          AppSettings.musicCassetteTheme,
          AppSettings.musicCassetteArtwork,
          AppSettings.musicCassetteShell,
          AppSettings.musicCassetteLabel,
          AppSettings.musicCassetteWindow,
          AppSettings.musicCassetteCounterPlacement,
          AppSettings.musicCassetteCounterStyle,
        ]),
        builder: (context, _) => ValueListenableBuilder<String>(
          valueListenable: AppSettings.musicCassetteTheme,
          builder: (context, skin, _) {
          if (!PlatformDetector.isTV() && skin == 'custom' && AppSettings.musicCassetteArtwork.value.isNotEmpty) {
            return _CustomCassetteArtwork(track: track, spin: spin, progress: progress);
          }
          if (skin == 'illustrated' && !PlatformDetector.isTV()) {
            return _IllustratedCassetteDeck(track: track, spin: spin, progress: progress);
          }
          return LayoutBuilder(
          builder: (context, constraints) {
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          final shellColor = Color(AppSettings.musicCassetteShell.value);
          final shellColors = PlatformDetector.isTV()
              ? switch (skin) {
                  'black' => const [Color(0xFF242424), Color(0xFF111111), Color(0xFF050505)],
                  'transparent' => const [Color(0xFF90A8B5), Color(0xFF4D6878), Color(0xFF233744)],
                  'silver' => const [Color(0xFFD4D6D8), Color(0xFF92979D), Color(0xFF555B62)],
                  _ => const [Color(0xFFB0AAA7), Color(0xFF9B9592), Color(0xFF88827F)],
                }
              : [
                  Color.lerp(shellColor, Colors.white, .20)!,
                  shellColor,
                  Color.lerp(shellColor, Colors.black, .38)!,
                ];
          final labelColor = PlatformDetector.isTV()
              ? (skin == 'black' ? const Color(0xFFBDBDBD) : skin == 'transparent' ? const Color(0xFFCADDE6) : skin == 'silver' ? const Color(0xFFE7E9EB) : const Color(0xFFFFF1D5))
              : Color(AppSettings.musicCassetteLabel.value);
          final windowColor = PlatformDetector.isTV()
              ? switch (skin) {
                  'black' => const Color(0xFF08090B),
                  'transparent' => const Color(0x553B6578),
                  'silver' => const Color(0xFF424A54),
                  _ => const Color(0xFF302820),
                }
              : Color(AppSettings.musicCassetteWindow.value);
          final windowBorder = PlatformDetector.isTV()
              ? switch (skin) {
                  'black' => const Color(0xFF777D86),
                  'transparent' => const Color(0xFFB9D8E7),
                  'silver' => const Color(0xFFD9DEE3),
                  _ => const Color(0xFF6B5140),
                }
              : Color.lerp(shellColor, Colors.white, .42)!;
          final tapeAccent = PlatformDetector.isTV()
              ? switch (skin) {
                  'black' => const Color(0xFF9FA7B1),
                  'transparent' => const Color(0xFF9CD7E8),
                  'silver' => const Color(0xFFE0E4E8),
                  _ => const Color(0xFFC99B52),
                }
              : Color.lerp(labelColor, const Color(0xFFB58A52), .42)!;
          return Container(
            padding: EdgeInsets.all(w * .035),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(w * .045),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: shellColors,
              ),
              border: Border.all(color: const Color(0xFFD9DCE0), width: 2),
              boxShadow: const [
                BoxShadow(color: Colors.black54, blurRadius: 24, offset: Offset(0, 12)),
                BoxShadow(color: Colors.white12, blurRadius: 2, spreadRadius: 1),
              ],
            ),
            child: Column(
              children: [
                Expanded(
                  flex: 4,
                  child: Container(
                    width: double.infinity,
                    padding: EdgeInsets.symmetric(horizontal: w * .035, vertical: h * .025),
                    decoration: BoxDecoration(
                      color: labelColor,
                      borderRadius: BorderRadius.circular(w * .018),
                      border: Border.all(color: const Color(0xFF17191E), width: 2),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: w * .105,
                          decoration: BoxDecoration(
                            color: const Color(0xFF242832),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Center(
                            child: Icon(Icons.graphic_eq_rounded, color: Color(0xFFB8D8E8), size: 22),
                          ),
                        ),
                        SizedBox(width: w * .035),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'MANNYPLAY  •  HIGH FIDELITY',
                                maxLines: 1,
                                overflow: TextOverflow.clip,
                                style: TextStyle(color: Color(0xFF30343B), fontSize: w * .027, fontWeight: FontWeight.w900, letterSpacing: 1.1),
                              ),
                              SizedBox(height: h * .012),
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Color(0xFF17191E), fontSize: w * .055, fontWeight: FontWeight.w900),
                              ),
                              Text(
                                track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Color(0xFF50545C), fontSize: w * .035, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(width: w * .025),
                        Container(
                          width: w * .10,
                          decoration: BoxDecoration(
                            color: const Color(0xFF30343B),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Center(child: Text('A', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 18))),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: h * .045),
                Expanded(
                  flex: 6,
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: windowColor,
                      borderRadius: BorderRadius.circular(w * .025),
                      border: Border.all(color: windowBorder, width: 1.8),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned(
                          left: w * .20,
                          right: w * .20,
                          top: h * .39,
                          child: Container(
                            height: h * .10,
                            decoration: BoxDecoration(
                              color: tapeAccent,
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 3)],
                            ),
                          ),
                        ),
                        if (!PlatformDetector.isTV() && AppSettings.musicCassetteCounterPlacement.value == 'window')
                          Positioned(top: 3, right: 6, child: _CassetteCounterOverlay(progress: progress)),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _TapeReel(angle: spin * math.pi * 2, size: math.min(w * .205, h * .60), tapeAmount: 1.0 - progress),
                            Container(
                              width: w * .13,
                              height: h * .44,
                              decoration: BoxDecoration(
                                color: const Color(0xFF282C33),
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(color: const Color(0xFF8E9299), width: 1.2),
                              ),
                              child: Center(
                                child: Icon(Icons.circle, color: tapeAccent, size: 13),
                              ),
                            ),
                            _TapeReel(angle: spin * math.pi * 2, size: math.min(w * .205, h * .60), tapeAmount: .12 + (progress * .88)),
                          ],
                        ),
                        Positioned(
                          bottom: h * .045,
                          left: w * .04,
                          right: w * .04,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: const [
                              _CassetteScrew(),
                              _CassetteScrew(),
                              _CassetteScrew(),
                              _CassetteScrew(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
          },
        );
          },
        ),
      );
}

class _CustomCassetteArtwork extends StatelessWidget {
  const _CustomCassetteArtwork({required this.track, required this.spin, required this.progress});
  final MusicTrack track;
  final double spin;
  final double progress;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.musicCassetteArtwork,
    builder: (context, data, _) {
      try {
        final comma = data.indexOf(',');
        if (comma < 0) return const Center(child: Text('Invalid cassette artwork'));
        final bytes = base64Decode(data.substring(comma + 1));
        final svg = data.startsWith('data:image/svg+xml');
        return ClipRRect(borderRadius: BorderRadius.circular(14), child: Stack(fit: StackFit.expand, children: [
          if (svg) SvgPicture.memory(bytes, fit: BoxFit.contain)
          else Image.memory(bytes, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Center(child: Text('Could not display artwork'))),
          if (AppSettings.musicCassetteCounterPlacement.value == 'window')
            Align(alignment: const Alignment(0, .35), child: _CassetteCounterOverlay(progress: progress)),
        ]));
      } catch (_) { return const Center(child: Text('Could not display cassette artwork')); }
    },
  );
}

class _CassetteCounterOverlay extends StatelessWidget {
  const _CassetteCounterOverlay({required this.progress});
  final double progress;
  @override
  Widget build(BuildContext context) {
    final duration = MusicPlayer.instance.duration.value;
    final elapsed = Duration(milliseconds: (duration.inMilliseconds * progress).round());
    return ValueListenableBuilder<String>(valueListenable: AppSettings.musicCassetteCounterStyle, builder: (context, style, _) =>
      Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .88), border: Border.all(color: Colors.white24), borderRadius: BorderRadius.circular(4)),
        child: Text(style == 'digital' ? _tapeCounter(elapsed) : '▰ ${_tapeCounter(elapsed)}',
          style: const TextStyle(color: Color(0xFFB8F2B4), fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1.4))));
  }
}

/// Flat, illustrated cassette skin inspired by the vintage vector reference:
/// cream label, bold colour bands, two animated reels and a simple cassette shell.
/// Artwork is drawn natively; playback controls remain in the player UI below.
class _IllustratedCassetteDeck extends StatelessWidget {
  const _IllustratedCassetteDeck({required this.track, required this.spin, required this.progress});
  final MusicTrack track;
  final double spin;
  final double progress;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final shell = Color(AppSettings.musicCassetteShell.value);
        final shellDark = shell.withValues(alpha: .72);
        final ink = const Color(0xFF171717);
        final paper = Color(AppSettings.musicCassetteLabel.value);
        return Container(
          padding: EdgeInsets.all(w * .025),
          decoration: BoxDecoration(
            color: shell,
            borderRadius: BorderRadius.circular(w * .045),
            border: Border.all(color: ink, width: 2),
            boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 20, offset: Offset(0, 10))],
          ),
          child: Column(children: [
            Expanded(
              flex: 4,
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.symmetric(horizontal: w * .035, vertical: h * .025),
                decoration: BoxDecoration(
                  color: paper,
                  border: Border.all(color: ink, width: 1.6),
                  borderRadius: BorderRadius.circular(w * .018),
                ),
                child: Column(children: [
                  Expanded(
                    child: Row(children: [
                      Container(
                        width: w * .075,
                        decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(3)),
                        child: Center(child: Text('A', style: TextStyle(color: paper, fontWeight: FontWeight.w900, fontSize: 17))),
                      ),
                      SizedBox(width: w * .025),
                      Expanded(child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('MANNYPLAY  •  SIDE A', maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: ink, fontSize: w * .022, fontWeight: FontWeight.w900, letterSpacing: 1.0)),
                          SizedBox(height: h * .008),
                          Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: ink, fontSize: w * .047, fontWeight: FontWeight.w900)),
                          Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: const Color(0xFF4B4944), fontSize: w * .029, fontWeight: FontWeight.w700)),
                        ],
                      )),
                    ]),
                  ),
                  Container(height: h * .018, color: Color.lerp(paper, shell, .30)!),
                  SizedBox(height: h * .012),
                  Container(height: h * .012, color: Color.lerp(shell, Colors.white, .42)!),
                ]),
              ),
            ),
            SizedBox(height: h * .035),
            Expanded(
              flex: 5,
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Color(AppSettings.musicCassetteWindow.value),
                  border: Border.all(color: shellDark, width: 2),
                  borderRadius: BorderRadius.circular(w * .025),
                ),
                child: Stack(children: [
                  Positioned(left: 0, right: 0, top: h * .10,
                    child: Container(height: h * .055, color: Color.lerp(paper, shell, .38)!)),
                  if (AppSettings.musicCassetteCounterPlacement.value == 'window')
                    Positioned(top: 3, right: 6, child: _CassetteCounterOverlay(progress: progress)),
                  Center(child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                    _TapeReel(angle: spin * math.pi * 2, size: math.min(w * .20, h * .58), tapeAmount: 1.0 - progress),
                    Container(
                      width: w * .13, height: h * .44,
                      decoration: BoxDecoration(color: const Color(0xFF3A3833), borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: const Color(0xFFE5D9C5), width: 1.4)),
                      child: const Center(child: Icon(Icons.circle, color: Color(0xFFD9CBB4), size: 12)),
                    ),
                    _TapeReel(angle: spin * math.pi * 2, size: math.min(w * .20, h * .58), tapeAmount: .12 + progress * .88),
                  ])),
                  Positioned(left: 8, right: 8, bottom: 5,
                    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: const [_CassetteScrew(), _CassetteScrew(), _CassetteScrew(), _CassetteScrew()])),
                ]),
              ),
            ),
            SizedBox(height: h * .035),
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              for (var i = 0; i < 6; i++)
                Container(
                  width: w * .035, height: h * .035,
                  decoration: BoxDecoration(color: shellDark, shape: BoxShape.circle, border: Border.all(color: ink, width: 1)),
                ),
            ]),
          ]),
        );
      });
}

String _tapeCounter(Duration position) {
  final seconds = position.inSeconds;
  final minutes = seconds ~/ 60;
  final remainder = seconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:${remainder.toString().padLeft(2, '0')}';
}

class _SintaxisTapeLines extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFFB9D1D5).withValues(alpha: .10)..strokeWidth = 1;
    for (var i = 1; i < 8; i++) {
      final x = size.width * i / 8;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }
  @override
  bool shouldRepaint(covariant _SintaxisTapeLines oldDelegate) => false;
}

class _CassetteScrew extends StatelessWidget {
  const _CassetteScrew();

  @override
  Widget build(BuildContext context) => Container(
        width: 6,
        height: 6,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: Color(0xFF9DA1A8),
          boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 2)],
        ),
      );
}

class _TapeReel extends StatelessWidget {
  const _TapeReel({required this.angle, required this.size, required this.tapeAmount});
  final double angle;
  final double size;
  final double tapeAmount;

  @override
  Widget build(BuildContext context) => Transform.rotate(
        angle: angle,
        child: SizedBox.square(
          dimension: size,
          child: CustomPaint(painter: _TapeReelPainter(tapeAmount: tapeAmount)),
        ),
      );
}

class _TapeReelPainter extends CustomPainter {
  const _TapeReelPainter({required this.tapeAmount});
  final double tapeAmount;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width * .48;
    final amount = tapeAmount.clamp(0.0, 1.0).toDouble();
    // A deeper sidewall and bright front flange make the reel visibly thicker.
    canvas.drawCircle(c.translate(0, r * .14), r, Paint()..color = const Color(0xFF30343B));
    canvas.drawCircle(c.translate(0, r * .07), r * .99, Paint()..color = const Color(0xFF656B74));
    canvas.drawCircle(c, r * 1.02, Paint()..color = const Color(0xFFB9BEC5));
    canvas.drawCircle(c, r, Paint()..shader = const LinearGradient(
      colors: [Color(0xFFE8EAED), Color(0xFF747B85), Color(0xFFD7DADF)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ).createShader(Offset.zero & size));

    // The wound tape pack shrinks on the supplying reel and grows on the receiving reel.
    final tapeOuter = r * (.50 + .27 * amount);
    final tapeInner = tapeOuter - r * (.085 + .035 * amount);
    canvas.drawCircle(c, tapeOuter, Paint()..color = const Color(0xFF17191E));
    canvas.drawCircle(c, tapeInner, Paint()..color = const Color(0xFF704B2D));
    canvas.drawCircle(c, tapeInner * .88, Paint()..color = const Color(0xFF24272D));
    canvas.drawCircle(c, r * .43, Paint()..color = const Color(0xFFB69B67));
    canvas.drawCircle(c, r * .32, Paint()..color = const Color(0xFF252932));

    final hole = Paint()..color = const Color(0xFFE5E7E9);
    for (var i = 0; i < 3; i++) {
      final a = i * math.pi * 2 / 3;
      canvas.drawCircle(
        Offset(c.dx + math.cos(a) * r * .22, c.dy + math.sin(a) * r * .22),
        r * .085,
        hole,
      );
    }
    canvas.drawCircle(c, r * .13, Paint()..color = const Color(0xFFE5E7E9));
    canvas.drawCircle(c, r * .065, Paint()..color = const Color(0xFF252932));
  }

  @override
  bool shouldRepaint(covariant _TapeReelPainter oldDelegate) =>
      oldDelegate.tapeAmount != tapeAmount;
}

class _Info extends StatelessWidget {
  const _Info({required this.track});
  final MusicTrack track;

  @override
  Widget build(BuildContext context) {
    final p = MusicPlayer.instance;
    return Column(children: [
      Text(track.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -.6, height: 1.15)),
      const SizedBox(height: 6),
      Pressable(
        onTap: track.artistId.isEmpty
            ? null
            : () {
                Navigator.of(context).maybePop();
                // Lands in whichever tab is showing; good enough for a jump to the artist.
                Future.delayed(const Duration(milliseconds: 380), () {
                  if (context.mounted) openArtist(context, track.artistId, track.artist);
                });
              },
        builder: (context, hovered, _) => Text(track.artist,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: hovered ? VyseDark.text : accentOf(context))),
      ),
      const SizedBox(height: 6),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        LikeButton(track: track, size: 24),
        const SizedBox(width: 6),
        IconButton(
          tooltip: 'Add to playlist',
          iconSize: 22,
          color: VyseDark.textDim,
          onPressed: () => showAddToPlaylist(context, [track]),
          icon: const MannyIcon.data(icon: Icons.playlist_add_rounded),
        ),
        IconButton(
          tooltip: 'Start radio from this song',
          iconSize: 21,
          color: VyseDark.textDim,
          onPressed: () => MusicPlayer.instance.startRadio(track),
          icon: const MannyIcon.data(icon: Icons.sensors_rounded),
        ),
      ]),
      if (p.error != null) ...[
        const SizedBox(height: 6),
        Text(p.error!, style: TextStyle(fontSize: 12, color: accentHotOf(context))),
      ],
    ]);
  }
}

class _Seek extends StatefulWidget {
  const _Seek({required this.player});
  final MusicPlayer player;

  @override
  State<_Seek> createState() => _SeekState();
}

class _SeekState extends State<_Seek> {
  double? _drag;

  // D-pad: one focus stop. Left and Right seek five seconds (further when held), Up and Down
  // move on.
  @override
  Widget build(BuildContext context) => DpadSeekStop(
        position: () => widget.player.position.value,
        duration: () => widget.player.duration.value,
        onSeek: (to) => widget.player.seek(to),
        stepSeconds: () => 5,
        builder: _bar,
      );

  Widget _bar(BuildContext context, Duration? sentTo) => ValueListenableBuilder<Duration>(
        valueListenable: widget.player.duration,
        builder: (context, total, _) => ValueListenableBuilder<Duration>(
          valueListenable: widget.player.position,
          builder: (context, pos, _) {
            final max = total.inMilliseconds.toDouble().clamp(1.0, double.infinity);
            final value = (_drag ?? sentTo?.inMilliseconds.toDouble() ?? pos.inMilliseconds.toDouble()).clamp(0.0, max);
            const style = TextStyle(fontSize: 11.5, color: VyseDark.textDim, fontFeatures: [FontFeature.tabularFigures()]);
            return Column(children: [
              SliderTheme(
                data: SliderThemeData(
                  trackHeight: 4,
                  activeTrackColor: accentOf(context),
                  inactiveTrackColor: Colors.white.withValues(alpha: .14),
                  thumbColor: Colors.white,
                  overlayColor: accentOf(context).withValues(alpha: .15),
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  trackShape: const RoundedRectSliderTrackShape(),
                ),
                child: Slider(
                  value: value,
                  max: max,
                  onChanged: (v) => setState(() => _drag = v),
                  onChangeEnd: (v) {
                    widget.player.seek(Duration(milliseconds: v.round()));
                    setState(() => _drag = null);
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(children: [
                  ValueListenableBuilder<String>(
                    valueListenable: AppSettings.musicTimeDisplay,
                    builder: (context, display, _) => Text(
                      display == 'counter'
                          ? _tapeCounter(Duration(milliseconds: value.round()))
                          : fmtClock(Duration(milliseconds: value.round())),
                      style: style.copyWith(
                        fontFeatures: display == 'counter' ? const [FontFeature.tabularFigures()] : null,
                        letterSpacing: display == 'counter' ? 1.2 : null,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(fmtClock(total), style: style),
                ]),
              ),
              ValueListenableBuilder<String>(
                valueListenable: AppSettings.musicCassetteCounterPlacement,
                builder: (context, placement, _) => !PlatformDetector.isTV() && placement == 'below'
                    ? Padding(
                        padding: const EdgeInsets.only(right: 24, top: 3),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: _CassetteCounterOverlay(
                            progress: total.inMilliseconds <= 0
                                ? 0
                                : (value / total.inMilliseconds).clamp(0.0, 1.0).toDouble(),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ]);
          },
        ),
      );
}

class _Transport extends StatelessWidget {
  const _Transport({required this.player});
  final MusicPlayer player;

  @override
  Widget build(BuildContext context) {
    final p = player;
    Widget side(IconData icon, String label, bool on, VoidCallback onTap) => IconButton(
          tooltip: label,
          onPressed: onTap,
          iconSize: 22,
          color: on ? accentOf(context) : VyseDark.textDim,
          icon: MannyIcon.data(icon: icon),
        );
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      side(Icons.shuffle_rounded, 'Shuffle', p.shuffle, p.toggleShuffle),
      const SizedBox(width: 10),
      IconButton(tooltip: 'Previous', onPressed: p.previous, iconSize: 34, icon: const MannyIcon.data(icon: Icons.skip_previous_rounded)),
      const SizedBox(width: 10),
      // With a D-pad, the page starts here. It stays while the song loads (a spinner in it), so
      // focus is on it from the start: on a TV the player comes up as a song is picked, before
      // it has been found, and with only a spinner here focus went to Close.
      DpadStart(
        child: PlayBubble(
          onTap: () {
            if (!p.resolving && !p.buffering) p.toggle();
          },
          size: 66,
          playing: p.playing,
          loading: p.resolving || p.buffering,
        ),
      ),
      const SizedBox(width: 10),
      IconButton(tooltip: 'Next', onPressed: p.next, iconSize: 34, icon: const MannyIcon.data(icon: Icons.skip_next_rounded)),
      const SizedBox(width: 10),
      side(
        p.repeat == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
        switch (p.repeat) { LoopMode.off => 'Repeat', LoopMode.all => 'Repeat all', LoopMode.one => 'Repeat one' },
        p.repeat != LoopMode.off,
        p.cycleRepeat,
      ),
    ]);
  }
}

class _Volume extends StatelessWidget {
  const _Volume({required this.player});
  final MusicPlayer player;

  @override
  Widget build(BuildContext context) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        MannyIcon.data(icon: player.volume == 0 ? Icons.volume_off_rounded : Icons.volume_down_rounded, size: 18, color: VyseDark.textDim),
        SizedBox(
          width: 180,
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              activeTrackColor: Colors.white.withValues(alpha: .8),
              inactiveTrackColor: Colors.white.withValues(alpha: .14),
              thumbColor: Colors.white,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
            ),
            // one focus stop for a D-pad: Left and Right turn it down and up
            child: DpadSlider(
              value: player.volume,
              max: 100,
              step: 5,
              onChanged: player.setVolume,
              child: Slider(value: player.volume, max: 100, onChanged: player.setVolume),
            ),
          ),
        ),
        const MannyIcon.data(icon: Icons.volume_up_rounded, size: 18, color: VyseDark.textDim),
      ]);
}

/// Synced lyrics follow the song (tap a line to jump there); plain lyrics just scroll.
class _LyricsView extends StatefulWidget {
  const _LyricsView({super.key, required this.track});
  final MusicTrack track;

  @override
  State<_LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<_LyricsView> {
  final _p = MusicPlayer.instance;
  late final Future<LyricsData> _future = _p.lyricsFor(widget.track);
  final _keys = <GlobalKey>[];
  List<SyncedLyricLine> _lines = const [];
  int _current = -1;
  // scrolled by hand (or walked with a remote): the lyrics stay where they were put for a while
  final _hands = FollowHold();

  @override
  void initState() {
    super.initState();
    _p.position.addListener(_follow);
  }

  @override
  void dispose() {
    _p.position.removeListener(_follow);
    super.dispose();
  }

  void _follow() {
    if (_lines.isEmpty) return;
    final pos = _p.position.value + const Duration(milliseconds: 250);
    var i = -1;
    for (var j = 0; j < _lines.length; j++) {
      if (_lines[j].timestamp <= pos) {
        i = j;
      } else {
        break;
      }
    }
    if (i == _current) return;
    setState(() => _current = i);
    final ctx = i >= 0 && !_hands.held ? _keys[i].currentContext : null;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignment: .4, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<LyricsData>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: accentOf(context))));
          }
          final d = snap.data;
          final synced = d != null && d.isSynced && d.syncedLines.isNotEmpty;
          if (d == null || (!synced && d.plainLyrics.trim().isEmpty)) {
            return const EmptyState(icon: Icons.lyrics_outlined, title: 'No lyrics', body: "We couldn't find lyrics for this song.");
          }
          if (!synced) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
              child: Text(d.plainLyrics, style: const TextStyle(fontSize: 17, height: 1.7, fontWeight: FontWeight.w600, color: Color(0xFFDCDCDC))),
            );
          }
          if (!identical(_lines, d.syncedLines)) {
            _lines = d.syncedLines;
            _keys
              ..clear()
              ..addAll(List.generate(_lines.length, (_) => GlobalKey()));
          }
          return EdgeFade(
            shader: (r) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
              stops: [0, .1, .85, 1],
            ).createShader(r),
            child: _hands.watch(
              child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 40, 20, 200),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (var i = 0; i < _lines.length; i++)
                  Pressable(
                    key: _keys[i],
                    // (a line picked is where the song goes: the lyrics follow it again at once)
                    onTap: () {
                      _hands.release();
                      _p.seek(_lines[i].timestamp);
                    },
                    builder: (context, hovered, _) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 260),
                        style: TextStyle(
                          fontSize: i == _current ? 24 : 20,
                          height: 1.3,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.4,
                          color: i == _current
                              ? VyseDark.text
                              : hovered
                                  ? Colors.white.withValues(alpha: .7)
                                  : Colors.white.withValues(alpha: i < _current ? .35 : .45),
                        ),
                        child: Text(_lines[i].text.isEmpty ? '♪' : _lines[i].text),
                      ),
                    ),
                  ),
              ]),
              ),
            ),
          );
        },
      );
}

class _QueueView extends StatelessWidget {
  const _QueueView({super.key});

  @override
  Widget build(BuildContext context) {
    final p = MusicPlayer.instance;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final up = p.upNext;
        if (up.isEmpty) {
          return const EmptyState(icon: Icons.queue_music_rounded, title: 'Nothing up next', body: 'Use "Play next" or "Add to queue" on any song.');
        }
        return ReorderableListView.builder(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 40),
          buildDefaultDragHandles: false,
          itemCount: up.length,
          // ignore: deprecated_member_use
          onReorder: reorderTo((from, to) => p.reorder(p.index + 1 + from, p.index + 1 + to)),
          itemBuilder: (context, i) {
            final t = up[i];
            return Pressable(
              key: ValueKey('q/$i/${t.id}'),
              onTap: () => p.jumpTo(p.index + 1 + i),
              builder: (context, hovered, _) => Container(
                height: 58,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: Colors.white.withValues(alpha: hovered ? .06 : 0),
                ),
                child: Row(children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: const MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(padding: EdgeInsets.all(6), child: MannyIcon.data(icon: Icons.drag_indicator_rounded, size: 18, color: VyseDark.textFaint)),
                    ),
                  ),
                  Artwork(url: t.coverUrl, size: 40, radius: 6),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: VyseDark.textDim)),
                    ]),
                  ),
                  // came on its own (autoplay or radio), not added by you
                  if (p.autoIds.contains(t.id))
                    Container(
                      margin: const EdgeInsets.only(left: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(5), color: Colors.white.withValues(alpha: .08)),
                      child: const Text('Autoplay', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: VyseDark.textFaint)),
                    ),
                  IconButton(
                    tooltip: 'Remove',
                    iconSize: 16,
                    color: VyseDark.textFaint,
                    onPressed: () => p.removeAt(p.index + 1 + i),
                    icon: const MannyIcon.data(icon: Icons.close_rounded),
                  ),
                ]),
              ),
            );
          },
        );
      },
    );
  }
}
