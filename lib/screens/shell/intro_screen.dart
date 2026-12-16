import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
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

  void _goHome() {
    if (_leaving || !mounted) return;
    _leaving = true;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 650),
        pageBuilder: (_, _, _) => Profiles.askNow
            ? WhoIsWatchingPage(
                atStart: true,
                then: () => const AppShell(),
              )
            : const AppShell(),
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

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final logoAsset = isLandscape
        ? 'branding/1.jpg'
        : 'branding/Stacked.jpg';
    final maxWidth = isLandscape
        ? (size.width * .72).clamp(240.0, 680.0)
        : (size.width * .88).clamp(220.0, 460.0);
    final maxHeight = isLandscape
        ? (size.height * .72).clamp(160.0, 420.0)
        : (size.height * .62).clamp(220.0, 560.0);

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
                            child: Platform.isAndroid
                                ? Image.asset(
                                    logoAsset,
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
