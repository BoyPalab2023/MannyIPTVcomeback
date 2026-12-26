import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/lean.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../data/app_settings.dart';

/// Optional first-install setup. Existing installations are migrated past this screen.
class FirstRunSetupScreen extends StatefulWidget {
  const FirstRunSetupScreen({super.key, required this.onComplete});

  final VoidCallback onComplete;

  @override
  State<FirstRunSetupScreen> createState() => _FirstRunSetupScreenState();
}

class _FirstRunSetupScreenState extends State<FirstRunSetupScreen> {
  static const _completedKey = 'onboarding.completed.v201';
  static const _interestsKey = 'onboarding.interests';
  int _step = 0;
  String _experience = 'auto';
  bool _dataSaver = true;
  final Set<String> _interests = {'Movies', 'Series', 'Anime'};
  bool _saving = false;

  String get _device {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return PlatformDetector.isTV() ? 'Android TV' : 'Android phone';
    }
    if (defaultTargetPlatform == TargetPlatform.windows) return 'Windows';
    return 'Your device';
  }

  Future<void> _finish() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      AppSettings.leanMotion.set(_experience == 'auto' ? '' : _experience == 'lite' ? 'on' : 'off');
      Lean.decide();
      AppSettings.mobileDataOptimization.set(_dataSaver);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_interestsKey, _interests.toList());
      await prefs.setBool(_completedKey, true);
    } finally {
      if (mounted) widget.onComplete();
    }
  }

  void _next() {
    if (_step < 3) {
      setState(() => _step++);
    } else {
      _finish();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final titles = ['Welcome', 'Choose your experience', 'Save your data', 'Make it yours'];
    final descriptions = [
      'Your entertainment, your way. Movies, series, anime, live TV, sports, manga and radio in one place.',
      'MannyPlay can adapt its interface to your device. You can change this anytime in Settings.',
      'Choose how MannyPlay should handle mobile data. Your preferred video quality will remain unchanged.',
      'Pick the entertainment you want to see. You can change these interests later.',
    ];
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF080B16),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.play_circle_fill_rounded, color: Color(0xFF168BFF), size: 34),
                        const SizedBox(width: 10),
                        const Text('MannyPlay', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                        const Spacer(),
                        Text('STEP ${_step + 1} OF 4', style: TextStyle(color: Colors.white.withValues(alpha: .62), fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
                      ],
                    ),
                    const SizedBox(height: 20),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: LinearProgressIndicator(value: (_step + 1) / 4, minHeight: 4, backgroundColor: Colors.white12, color: accent),
                    ),
                    const Spacer(),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      child: Column(
                        key: ValueKey(_step),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(titles[_step], style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 10),
                          Text(descriptions[_step], style: TextStyle(color: Colors.white.withValues(alpha: .72), fontSize: 15, height: 1.5)),
                          const SizedBox(height: 28),
                          if (_step == 0) _panel(
                            icon: Icons.devices_rounded,
                            title: 'Device detected',
                            subtitle: 'MannyPlay is setting up for $_device. The layout and controls will adapt automatically.',
                          ),
                          if (_step == 1) Column(
                            children: [
                              _choice('auto', 'Automatic', 'Recommended. Detects low-end Android devices and adjusts the interface.', Icons.auto_awesome_rounded),
                              _choice('lite', 'Lite UI', 'Fewer animations and visual effects for smoother navigation.', Icons.speed_rounded),
                              _choice('full', 'Full UI', 'Keep the full visual experience.', Icons.high_quality_rounded),
                            ],
                          ),
                          if (_step == 2) _panel(
                            icon: Icons.network_check_rounded,
                            title: 'Optimize mobile data',
                            subtitle: 'On Android phones, use a data-friendly starting quality on cellular networks when quality is set to Auto or Best. Wi-Fi and manual quality choices are respected.',
                            trailing: Switch(value: _dataSaver, onChanged: (v) => setState(() => _dataSaver = v), activeColor: accent),
                          ),
                          if (_step == 3) Wrap(
                            spacing: 9,
                            runSpacing: 9,
                            children: [
                              for (final item in ['Movies', 'Series', 'Anime', 'Manga', 'Live TV', 'Sports', 'Radio'])
                                FilterChip(
                                  selected: _interests.contains(item),
                                  label: Text(item),
                                  avatar: Icon(_interestIcon(item), size: 18),
                                  onSelected: (v) => setState(() => v ? _interests.add(item) : _interests.remove(item)),
                                  selectedColor: accent.withValues(alpha: .24),
                                  checkmarkColor: Colors.white,
                                  labelStyle: const TextStyle(color: Colors.white),
                                  backgroundColor: Colors.white.withValues(alpha: .07),
                                  side: BorderSide(color: Colors.white.withValues(alpha: .12)),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: _saving ? null : _next,
                      style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(54), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                      child: Text(_step == 3 ? 'Start Watching' : 'Continue', style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                    TextButton(
                      onPressed: _saving ? null : _finish,
                      child: Text(_step == 3 ? 'Finish later in Settings' : 'Skip setup', style: TextStyle(color: Colors.white.withValues(alpha: .68))),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _choice(String value, String title, String subtitle, IconData icon) {
    final selected = _experience == value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => setState(() => _experience = value),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF168BFF).withValues(alpha: .16) : Colors.white.withValues(alpha: .045),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? const Color(0xFF168BFF) : Colors.white12, width: selected ? 1.5 : 1),
          ),
          child: Row(
            children: [
              Icon(icon, color: selected ? const Color(0xFF55AFFF) : Colors.white70, size: 25),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: .65), fontSize: 12, height: 1.35)),
              ])),
              if (selected) const Icon(Icons.check_circle_rounded, color: Color(0xFF55AFFF)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _panel({required IconData icon, required String title, required String subtitle, Widget? trailing}) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: .055), borderRadius: BorderRadius.circular(18), border: Border.all(color: Colors.white12)),
    child: Row(children: [
      Icon(icon, color: const Color(0xFF55AFFF), size: 28),
      const SizedBox(width: 14),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: .68), fontSize: 13, height: 1.4)),
      ])),
      if (trailing != null) trailing,
    ]),
  );

  IconData _interestIcon(String value) => switch (value) {
    'Movies' => Icons.movie_outlined,
    'Series' => Icons.tv_outlined,
    'Anime' => Icons.animation_outlined,
    'Manga' => Icons.menu_book_outlined,
    'Live TV' => Icons.live_tv_outlined,
    'Sports' => Icons.sports_soccer_outlined,
    _ => Icons.radio_outlined,
  };
}
