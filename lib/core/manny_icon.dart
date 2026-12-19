import 'package:flutter/material.dart';

import '../data/app_settings.dart';

/// App-wide navigation icon renderer. The default branch preserves the existing icon exactly.
class MannyIcon extends StatelessWidget {
  const MannyIcon({
    super.key,
    required this.id,
    required this.fallback,
    this.size = 24,
    this.color,
  });

  final String id;
  final IconData fallback;
  final double size;
  final Color? color;

  static const _outlined = <String, IconData>{
    'home': Icons.home_outlined, 'live': Icons.live_tv_outlined,
    'movies': Icons.movie_outlined, 'tv': Icons.tv_outlined,
    'discover': Icons.explore_outlined, 'search': Icons.search_outlined,
    'list': Icons.bookmark_border, 'downloads': Icons.download_outlined,
    'history': Icons.history, 'servers': Icons.dns_outlined,
    'addons': Icons.extension_outlined, 'settings': Icons.settings_outlined,
    'shorts': Icons.smart_display_outlined, 'top': Icons.star_border,
    'manga': Icons.menu_book_outlined, 'novels': Icons.history_edu_outlined,
    'music': Icons.music_note_outlined, 'audiobooks': Icons.headphones_outlined,
    'radio': Icons.radio_outlined, 'profile': Icons.person_outline,
    'more': Icons.more_horiz,
  };

  static const _rounded = <String, IconData>{
    'home': Icons.home_rounded, 'live': Icons.live_tv_rounded,
    'movies': Icons.movie_creation_rounded, 'tv': Icons.tv_rounded,
    'discover': Icons.explore_rounded, 'search': Icons.search_rounded,
    'list': Icons.bookmark_rounded, 'downloads': Icons.download_rounded,
    'history': Icons.history_rounded, 'servers': Icons.dns_rounded,
    'addons': Icons.extension_rounded, 'settings': Icons.settings_rounded,
    'shorts': Icons.smart_display_rounded, 'top': Icons.star_rounded,
    'manga': Icons.menu_book_rounded, 'novels': Icons.history_edu_rounded,
    'music': Icons.music_note_rounded, 'audiobooks': Icons.headphones_rounded,
    'radio': Icons.radio_rounded, 'profile': Icons.person_rounded,
    'more': Icons.more_horiz_rounded,
  };

  static const _sharp = <String, IconData>{
    'home': Icons.home, 'live': Icons.live_tv,
    'movies': Icons.movie, 'tv': Icons.tv,
    'discover': Icons.explore, 'search': Icons.search,
    'list': Icons.bookmark, 'downloads': Icons.download,
    'history': Icons.history, 'servers': Icons.dns,
    'addons': Icons.extension, 'settings': Icons.settings,
    'shorts': Icons.smart_display, 'top': Icons.star,
    'manga': Icons.menu_book, 'novels': Icons.history_edu,
    'music': Icons.music_note, 'audiobooks': Icons.headphones,
    'radio': Icons.radio, 'profile': Icons.person,
    'more': Icons.more_horiz,
  };

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: AppSettings.iconStyle,
      builder: (context, style, _) {
        final icon = switch (style) {
          'outlined' => _outlined[id],
          'rounded' => _rounded[id],
          'sharp' => _sharp[id],
          _ => null,
        };
        return Icon(icon ?? fallback, size: size, color: color);
      },
    );
  }
}
