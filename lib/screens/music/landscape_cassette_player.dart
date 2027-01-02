import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../data/music/music_player.dart';
import '../../models/music/music_track.dart';

/// Responsive landscape-only music deck for phones and Android TV.
/// Uses the real queue/player state; decorative cassette motion never drives playback.
class LandscapeCassettePlayer extends StatefulWidget {
  const LandscapeCassettePlayer({super.key, required this.track, required this.onClose});

  final MusicTrack track;
  final VoidCallback onClose;

  @override
  State<LandscapeCassettePlayer> createState() => _LandscapeCassettePlayerState();
}

class _LandscapeCassettePlayerState extends State<LandscapeCassettePlayer> {
  final MusicPlayer _player = MusicPlayer.instance;
  bool _sideB = false;

  String _clock(Duration value) {
    final minutes = value.inMinutes.remainder(100).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Future<void> _seekBy(int seconds) async {
    final target = _player.position.value + Duration(seconds: seconds);
    final total = _player.duration.value;
    final bounded = target < Duration.zero
        ? Duration.zero
        : (total > Duration.zero && target > total ? total : target);
    await _player.seek(bounded);
  }

  void _showQueue() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1D1B1A),
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .72,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('UP NEXT', style: TextStyle(
                        color: Color(0xFFE8E3DA), fontSize: 13,
                        fontWeight: FontWeight.w800, letterSpacing: 1.4,
                      )),
                    ),
                    IconButton(
                      tooltip: 'Close queue',
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(Icons.close, color: Color(0xFFC8C2B8)),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: _player,
                  builder: (context, _) {
                    final tracks = _player.upNext;
                    if (tracks.isEmpty) {
                      return const Center(
                        child: Text('Nothing queued yet', style: TextStyle(color: Color(0xFFC8C2B8))),
                      );
                    }
                    return ListView.builder(
                      itemCount: tracks.length,
                      itemBuilder: (context, index) {
                        final item = tracks[index];
                        return ListTile(
                          dense: true,
                          leading: Text('${(index + 1).toString().padLeft(2, '0')}',
                              style: const TextStyle(color: Color(0xFFFF6A1A), fontFamily: 'monospace')),
                          title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0xFFF4F1EA))),
                          subtitle: Text(item.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0xFFC8C2B8))),
                          onTap: () {
                            _player.jumpTo(_player.index + 1 + index);
                            Navigator.pop(sheetContext);
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTv = MediaQuery.sizeOf(context).shortestSide >= 600;
    final compact = !isTv;
    final pad = compact ? 8.0 : 20.0;
    return AnimatedBuilder(
      animation: Listenable.merge([_player, _player.position, _player.duration]),
      builder: (context, _) {
        final position = _player.position.value;
        final duration = _player.duration.value;
        final progress = duration.inMilliseconds <= 0
            ? 0.0
            : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0).toDouble();
        final totalSeconds = duration.inSeconds;
        final counter = (position.inSeconds ~/ 1).toString().padLeft(4, '0');
        final height = MediaQuery.sizeOf(context).height;
        final reelSize = (height * (compact ? .19 : .25)).clamp(46.0, compact ? 76.0 : 132.0);
        final textColor = const Color(0xFFF4F1EA);
        final muted = const Color(0xFFC8C2B8);
        const accent = Color(0xFFFF6A1A);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 7,
              child: Padding(
                padding: EdgeInsets.all(pad),
                child: Column(
                  children: [
                    Expanded(
                      child: Container(
                        padding: EdgeInsets.all(compact ? 9 : 20),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFFB8B2AE), Color(0xFF77716D), Color(0xFF393633)],
                          ),
                          borderRadius: BorderRadius.circular(compact ? 12 : 22),
                          border: Border.all(color: const Color(0xFFBEB8B2), width: 1.4),
                          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 18, offset: Offset(0, 8))],
                        ),
                        child: Column(
                          children: [
                            Expanded(
                              flex: 4,
                              child: Container(
                                width: double.infinity,
                                padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 22, vertical: compact ? 5 : 12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFF1D5),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: const Color(0xFF3B342E), width: 1.2),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: compact ? 34 : 58,
                                      decoration: BoxDecoration(color: const Color(0xFF282B31), borderRadius: BorderRadius.circular(5)),
                                      child: const Center(child: Icon(Icons.graphic_eq, color: Color(0xFFFF6A1A), size: 25)),
                                    ),
                                    SizedBox(width: compact ? 8 : 18),
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('MANNYPLAY  •  STEREO DECK',
                                              maxLines: 1, overflow: TextOverflow.ellipsis,
                                              style: TextStyle(color: const Color(0xFF51483F), fontSize: compact ? 8 : 11,
                                                  fontWeight: FontWeight.w900, letterSpacing: 1)),
                                          const SizedBox(height: 3),
                                          Text(widget.track.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                              style: TextStyle(color: const Color(0xFF17191E), fontSize: compact ? 15 : 25,
                                                  fontWeight: FontWeight.w900)),
                                          Text(widget.track.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                                              style: TextStyle(color: const Color(0xFF50545C), fontSize: compact ? 10 : 15,
                                                  fontWeight: FontWeight.w700)),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    InkWell(
                                      borderRadius: BorderRadius.circular(5),
                                      onTap: () => setState(() => _sideB = !_sideB),
                                      child: Container(
                                        padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 16, vertical: compact ? 6 : 10),
                                        decoration: BoxDecoration(color: const Color(0xFF30343B), borderRadius: BorderRadius.circular(5)),
                                        child: Text(_sideB ? 'SIDE B' : 'SIDE A',
                                            style: TextStyle(color: Colors.white, fontSize: compact ? 9 : 12, fontWeight: FontWeight.w900)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            SizedBox(height: compact ? 7 : 14),
                            Expanded(
                              flex: 6,
                              child: Container(
                                width: double.infinity,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF171A20),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFFB8C0C8), width: 1.2),
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Positioned(
                                      left: 0, right: 0, bottom: compact ? 6 : 12,
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 24),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(20),
                                          child: LinearProgressIndicator(
                                            value: progress,
                                            minHeight: compact ? 3 : 5,
                                            backgroundColor: Colors.white12,
                                            valueColor: const AlwaysStoppedAnimation(accent),
                                          ),
                                        ),
                                      ),
                                    ),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                      children: [
                                        _DeckReel(size: reelSize, progress: 1 - progress, spinning: _player.playing),
                                        Container(
                                          width: compact ? 24 : 52,
                                          height: compact ? 32 : 64,
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF292D34),
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: Colors.white24),
                                          ),
                                          child: Icon(Icons.circle, color: accent.withValues(alpha: .75), size: compact ? 9 : 16),
                                        ),
                                        _DeckReel(size: reelSize, progress: progress, spinning: _player.playing),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            SizedBox(height: compact ? 6 : 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text('TAPE COUNTER', style: TextStyle(color: const Color(0xFF26221F), fontSize: compact ? 8 : 10,
                                        fontWeight: FontWeight.w900, letterSpacing: 1)),
                                    Text('${_clock(position)} / ${_clock(duration)}',
                                        style: TextStyle(color: const Color(0xFF17191E), fontSize: compact ? 11 : 16,
                                            fontWeight: FontWeight.w800, fontFamily: 'monospace')),
                                  ]),
                                ),
                                Container(
                                  padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 14, vertical: compact ? 5 : 9),
                                  decoration: BoxDecoration(color: const Color(0xFF17191E), borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: Colors.white24)),
                                  child: Text(counter, style: TextStyle(color: accent, fontSize: compact ? 14 : 22,
                                      fontWeight: FontWeight.w900, fontFamily: 'monospace', letterSpacing: 2)),
                                ),
                                SizedBox(width: compact ? 5 : 10),
                                IconButton(
                                  tooltip: 'Reset counter / return to start',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _player.seek(Duration.zero),
                                  icon: Icon(Icons.restart_alt, color: const Color(0xFF26221F), size: compact ? 19 : 25),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: compact ? 7 : 14),
                    Row(
                      children: [
                        Expanded(child: _DeckButton(icon: Icons.fast_rewind, label: 'REW', compact: compact,
                            onTap: () => _seekBy(-10))),
                        SizedBox(width: compact ? 5 : 10),
                        Expanded(child: _DeckButton(icon: Icons.skip_previous, label: 'PREV', compact: compact,
                            onTap: _player.previous)),
                        SizedBox(width: compact ? 5 : 10),
                        Expanded(child: _DeckButton(icon: _player.playing ? Icons.pause : Icons.play_arrow,
                            label: _player.playing ? 'PAUSE' : 'PLAY', compact: compact, primary: true,
                            onTap: _player.toggle)),
                        SizedBox(width: compact ? 5 : 10),
                        Expanded(child: _DeckButton(icon: Icons.skip_next, label: 'NEXT', compact: compact,
                            onTap: _player.next)),
                        SizedBox(width: compact ? 5 : 10),
                        Expanded(child: _DeckButton(icon: Icons.fast_forward, label: 'FF', compact: compact,
                            onTap: () => _seekBy(10))),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(width: compact ? 2 : 10),
            Expanded(
              flex: 5,
              child: Padding(
                padding: EdgeInsets.fromLTRB(compact ? 2 : 8, pad, pad, pad),
                child: Column(
                  children: [
                    Container(
                      padding: EdgeInsets.all(compact ? 9 : 18),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D0C0B).withValues(alpha: .85),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF3A3632)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            const Icon(Icons.volume_up, color: accent, size: 17),
                            const SizedBox(width: 7),
                            Expanded(child: Text('OUTPUT LEVEL', style: TextStyle(color: muted, fontSize: compact ? 9 : 12,
                                fontWeight: FontWeight.w900, letterSpacing: 1))),
                            Text('${_player.volume.round()}%', style: TextStyle(color: textColor, fontSize: compact ? 10 : 13,
                                fontFamily: 'monospace')),
                          ]),
                          SizedBox(height: compact ? 4 : 10),
                          SliderTheme(
                            data: SliderThemeData(
                              trackHeight: compact ? 2 : 4,
                              thumbShape: RoundSliderThumbShape(enabledThumbRadius: compact ? 5 : 7),
                              activeTrackColor: accent,
                              inactiveTrackColor: Colors.white12,
                              thumbColor: accent,
                            ),
                            child: Slider(value: _player.volume.clamp(0, 100), min: 0, max: 100,
                                onChanged: _player.setVolume),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: compact ? 8 : 14),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF0D0C0B).withValues(alpha: .82),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF3A3632)),
                        ),
                        child: Column(
                          children: [
                            Padding(
                              padding: EdgeInsets.fromLTRB(compact ? 10 : 16, compact ? 8 : 14, 6, compact ? 4 : 8),
                              child: Row(children: [
                                Expanded(child: Text('TAPE LIBRARY  ·  UP NEXT',
                                    style: TextStyle(color: muted, fontSize: compact ? 9 : 12, fontWeight: FontWeight.w900, letterSpacing: 1))),
                                IconButton(
                                  tooltip: 'Open full queue',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: _showQueue,
                                  icon: const Icon(Icons.open_in_full, color: accent, size: 17),
                                ),
                              ]),
                            ),
                            Expanded(
                              child: Builder(builder: (context) {
                                final next = _player.upNext;
                                if (next.isEmpty) {
                                  return Center(child: Text('Queue is empty', style: TextStyle(color: muted, fontSize: compact ? 10 : 13)));
                                }
                                return ListView.builder(
                                  padding: EdgeInsets.zero,
                                  itemCount: math.min(next.length, compact ? 3 : 6),
                                  itemBuilder: (context, index) {
                                    final item = next[index];
                                    return InkWell(
                                      onTap: () => _player.jumpTo(_player.index + 1 + index),
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 14, vertical: compact ? 5 : 9),
                                        child: Row(children: [
                                          Text('${(index + 1).toString().padLeft(2, '0')}',
                                              style: TextStyle(color: accent, fontSize: compact ? 9 : 11, fontFamily: 'monospace')),
                                          SizedBox(width: compact ? 7 : 12),
                                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                            Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                                style: TextStyle(color: textColor, fontSize: compact ? 10 : 13, fontWeight: FontWeight.w700)),
                                            Text(item.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                                                style: TextStyle(color: muted, fontSize: compact ? 8 : 10)),
                                          ])),
                                          Icon(Icons.play_arrow, color: muted, size: compact ? 13 : 17),
                                        ]),
                                      ),
                                    );
                                  },
                                );
                              }),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: compact ? 6 : 12),
                    Row(
                      children: [
                        Expanded(child: _DeckModeButton(icon: Icons.shuffle, label: 'SHUFFLE', active: _player.shuffle,
                            onTap: _player.toggleShuffle)),
                        SizedBox(width: compact ? 6 : 12),
                        Expanded(child: _DeckModeButton(icon: Icons.repeat, label: 'REPEAT ${_player.repeat.name.toUpperCase()}',
                            active: _player.repeat != LoopMode.off, onTap: _player.cycleRepeat)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DeckReel extends StatefulWidget {
  const _DeckReel({required this.size, required this.progress, required this.spinning});
  final double size;
  final double progress;
  final bool spinning;

  @override
  State<_DeckReel> createState() => _DeckReelState();
}

class _DeckReelState extends State<_DeckReel> with SingleTickerProviderStateMixin {
  late final AnimationController _rotation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );

  @override
  void initState() {
    super.initState();
    if (widget.spinning) _rotation.repeat();
  }

  @override
  void didUpdateWidget(covariant _DeckReel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.spinning && !_rotation.isAnimating) {
      _rotation.repeat();
    } else if (!widget.spinning && _rotation.isAnimating) {
      _rotation.stop();
    }
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _rotation,
    builder: (context, _) => Transform.rotate(
      angle: _rotation.value * math.pi * 2,
      child: SizedBox(
        width: widget.size, height: widget.size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const RadialGradient(colors: [Color(0xFFBFC3C8), Color(0xFF626871), Color(0xFF242830)]),
            border: Border.all(color: const Color(0xFFD6D9DD), width: 2),
            boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 5)],
          ),
          child: Center(
            child: Container(
              width: widget.size * (.40 + .32 * widget.progress),
              height: widget.size * (.40 + .32 * widget.progress),
              decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFF171A20),
                  border: Border.all(color: const Color(0xFFB5BAC2), width: 2)),
              child: Icon(Icons.add, color: const Color(0xFFFF6A1A), size: widget.size * .24),
            ),
          ),
        ),
      ),
    ),
  );
}

class _DeckButton extends StatelessWidget {
  const _DeckButton({required this.icon, required this.label, required this.compact, required this.onTap, this.primary = false});
  final IconData icon;
  final String label;
  final bool compact;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: primary ? const Color(0xFFFF6A1A) : const Color(0xFF282523),
    borderRadius: BorderRadius.circular(6),
    child: InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 5 : 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: primary ? const Color(0xFF141312) : const Color(0xFFF4F1EA), size: compact ? 18 : 25),
          SizedBox(height: compact ? 1 : 4),
          Text(label, style: TextStyle(color: primary ? const Color(0xFF141312) : const Color(0xFFC8C2B8),
              fontSize: compact ? 7 : 10, fontWeight: FontWeight.w900, letterSpacing: .5)),
        ]),
      ),
    ),
  );
}

class _DeckModeButton extends StatelessWidget {
  const _DeckModeButton({required this.icon, required this.label, required this.active, required this.onTap});
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onTap,
    icon: Icon(icon, size: 15),
    label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800)),
    style: OutlinedButton.styleFrom(
      foregroundColor: active ? const Color(0xFFFF6A1A) : const Color(0xFFC8C2B8),
      side: BorderSide(color: active ? const Color(0xFFFF6A1A) : const Color(0xFF3A3632)),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      visualDensity: VisualDensity.compact,
    ),
  );
}
