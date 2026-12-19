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
    'back': Icons.arrow_back_outlined, 'close': Icons.close,
    'add': Icons.add_outlined, 'play': Icons.play_arrow_outlined,
    'pause': Icons.pause_outlined, 'next': Icons.skip_next_outlined,
    'previous': Icons.skip_previous_outlined, 'shuffle': Icons.shuffle,
    'queue': Icons.queue_music_outlined, 'volume': Icons.volume_up_outlined,
    'filter': Icons.tune, 'star': Icons.star_border,
    'delete': Icons.delete_outline, 'check': Icons.check,
    'refresh': Icons.refresh, 'expand': Icons.expand_more,
    'bookmark': Icons.bookmark_border, 'manage_search': Icons.manage_search,
    'spellcheck': Icons.spellcheck, 'info': Icons.info_outline,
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
    'back': Icons.arrow_back_rounded, 'close': Icons.close_rounded,
    'add': Icons.add_rounded, 'play': Icons.play_arrow_rounded,
    'pause': Icons.pause_rounded, 'next': Icons.skip_next_rounded,
    'previous': Icons.skip_previous_rounded, 'shuffle': Icons.shuffle_rounded,
    'queue': Icons.queue_music_rounded, 'volume': Icons.volume_up_rounded,
    'filter': Icons.tune_rounded, 'star': Icons.star_rounded,
    'delete': Icons.delete_rounded, 'check': Icons.check_rounded,
    'refresh': Icons.refresh_rounded, 'expand': Icons.expand_more_rounded,
    'bookmark': Icons.bookmark_rounded, 'manage_search': Icons.manage_search_rounded,
    'spellcheck': Icons.spellcheck_rounded, 'info': Icons.info_rounded,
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
    'back': Icons.arrow_back, 'close': Icons.close,
    'add': Icons.add, 'play': Icons.play_arrow,
    'pause': Icons.pause, 'next': Icons.skip_next,
    'previous': Icons.skip_previous, 'shuffle': Icons.shuffle,
    'queue': Icons.queue_music, 'volume': Icons.volume_up,
    'filter': Icons.tune, 'star': Icons.star,
    'delete': Icons.delete, 'check': Icons.check,
    'refresh': Icons.refresh, 'expand': Icons.expand_more,
    'bookmark': Icons.bookmark, 'manage_search': Icons.manage_search,
    'spellcheck': Icons.spellcheck, 'info': Icons.info,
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
