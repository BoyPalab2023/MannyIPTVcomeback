import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme.dart';
import '../../core/nav.dart' show rootNavigatorKey;
import 'first_run_setup_screen.dart';
import '../../data/catalog/tmdb.dart';
import 'shell.dart';
import '../../data/profiles/profiles.dart';
import '../profiles/profiles_page.dart' show WhoIsWatchingPage;

/// MannyPlay full-wordmark boot screen.
class IntroScreen extends StatefulWidget {
  const IntroScreen({super.key});

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _leaving = false;
  late final _mark = CurvedAnimation(
    parent: _c,
    curve: const Interval(0, .72, curve: Curves.easeOutCubic),
  );
  late final _exit = CurvedAnimation(
    parent: _c,
    curve: const Interval(.88, 1, curve: Curves.easeInCubic),
  );

  @override
  void initState() {
    super.initState();
    HomeFeed.instance.warmUp();
    _c.forward().whenComplete(_goHome);
  }

  Future<void> _goHome() async {
    if (_leaving || !mounted) return;
    _leaving = true;
    const completedKey = 'onboarding.completed.v201';
    final prefs = await SharedPreferences.getInstance();
    var completed = prefs.getBool(completedKey) == true;
    if (!completed) {
      // Existing installations already have saved app data. Mark them as migrated so an
      // update never interrupts a returning viewer with first-run setup.
      const legacyKeys = {
        'look.theme', 'profile.name', 'play.quality', 'device.lean',
        'watch.progress', 'addons.list', 'sources.off', 'play.streaming',
        'list.grid', 'device.brightness', 'play.autoNext',
      };
      if (prefs.getKeys().any(legacyKeys.contains)) {
        await prefs.setBool(completedKey, true);
        completed = true;
      }
    }
    if (!mounted) return;
    final nav = rootNavigatorKey.currentState;
    if (nav == null) return;
    nav.pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 650),
        pageBuilder: (_, _, _) => completed
            ? _mainPage()
            : FirstRunSetupScreen(
                onComplete: () {
                  rootNavigatorKey.currentState?.pushReplacement(
                    PageRouteBuilder(
                      transitionDuration: const Duration(milliseconds: 450),
                      pageBuilder: (_, _, _) => _mainPage(),
                      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
                    ),
                  );
                },
              ),
        transitionsBuilder: (_, a, _, child) {
          final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
          return FadeTransition(
            opacity: t,
            child: ScaleTransition(
              scale: Tween(begin: 1.03, end: 1.0).animate(t),
              child: child,
            ),
          );
        },
      ),
    );
  }

  Widget _mainPage() => Profiles.askNow
      ? WhoIsWatchingPage(atStart: true, then: () => const AppShell())
      : const AppShell();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final maxWidth = isLandscape
        ? (size.width * .90).clamp(280.0, 900.0)
        : (size.width * .94).clamp(240.0, 680.0);
    final maxHeight = isLandscape
        ? (size.height * .84).clamp(180.0, 620.0)
        : (size.height * .84).clamp(280.0, 760.0);

    return Scaffold(
      backgroundColor: VyseColors.bg,
      body: CallbackShortcuts(
        bindings: {
          for (final key in [
            LogicalKeyboardKey.enter,
            LogicalKeyboardKey.numpadEnter,
            LogicalKeyboardKey.select,
            LogicalKeyboardKey.gameButtonA,
            LogicalKeyboardKey.space,
            LogicalKeyboardKey.escape,
            LogicalKeyboardKey.goBack,
            LogicalKeyboardKey.browserBack,
            LogicalKeyboardKey.gameButtonB,
          ])
            SingleActivator(key, includeRepeats: false): _goHome,
        },
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _goHome,
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final exit = _exit.value;
                return Opacity(
                  opacity: 1 - exit,
                  child: Transform.scale(
                    scale: 1 + exit * .06,
                    child: Center(
                      child: Opacity(
                        opacity: _mark.value,
                        child: Transform.scale(
                          scale: .96 + (_mark.value * .04),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: maxWidth.toDouble(),
                              maxHeight: maxHeight.toDouble(),
                            ),
                            child: (Platform.isAndroid || Platform.isWindows)
                                ? Image.asset(
                                    'assets/brand/mannyplay_splash_logo.png',
                                    fit: BoxFit.contain,
                                    filterQuality: FilterQuality.high,
                                    gaplessPlayback: true,
                                    semanticLabel: 'MannyPlay',
                                  )
                                : SvgPicture.asset(
                                    'assets/brand/mannyplay_mark.svg',
                                    fit: BoxFit.contain,
                                    semanticsLabel: 'MannyPlay',
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
