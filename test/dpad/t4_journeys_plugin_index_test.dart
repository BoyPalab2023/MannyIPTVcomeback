// Public Stremio add-ons: the official index and Cinemeta's community catalogue.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/screens/profile/public_addons_page.dart';
import 'package:vyse_tv/widgets/common.dart';

import 'bed/phase6_pages.dart' show pressOn;
import 'bed/phase8_pages.dart' show openSettings;
import 'harness.dart';

Map<String, Object?> _manifest(
  String id,
  String name, {
  List<String> resources = const ['stream'],
  bool adult = false,
  bool needsSetup = false,
}) => {
  'id': id,
  'name': name,
  'version': '1.0.0',
  'description': '$name description',
  'resources': resources,
  'types': ['movie', 'series'],
  if (adult || needsSetup)
    'behaviorHints': {
      if (adult) 'adult': true,
      if (needsSetup) ...{'configurable': true, 'configurationRequired': true},
    },
};

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  late FakeRoute route;
  var communityUp = true;
  var officialUp = true;

  setUp(() {
    route = Bed.http.route;
    communityUp = true;
    officialUp = true;
    Addons.list.value = const [];
    AppSettings.addons.set('[]');
    Bed.http.route = (method, uri) => switch (uri.host) {
      'v3-cinemeta.strem.io' => communityUp
          ? FakeReply(
              200,
              utf8.encode(jsonEncode({
                'addons': [
                  {
                    'transportUrl': 'https://repos.test/community/manifest.json',
                    'manifest': _manifest('test.community', 'Community Streamer'),
                  },
                  {
                    'transportUrl': 'https://repos.test/subtitles/manifest.json',
                    'manifest': _manifest('test.subtitles', 'Community Subtitles', resources: ['subtitles']),
                  },
                  {
                    'transportUrl': 'https://repos.test/unsupported/manifest.json',
                    'manifest': _manifest('test.unsupported', 'Unsupported', resources: ['player']),
                  },
                  {
                    'transportUrl': 'https://repos.test/adult/manifest.json',
                    'manifest': _manifest('test.adult', 'Adult Add-on', adult: true),
                  },
                  {
                    'transportUrl': 'https://repos.test/setup/manifest.json',
                    'manifest': _manifest('test.setup', 'Needs Setup', needsSetup: true),
                  },
                ],
              })),
              type: 'application/json',
            )
          : const FakeReply(503, []),
      'raw.githubusercontent.com' => officialUp
          ? FakeReply(
              200,
              utf8.encode(jsonEncode([
                {
                  'transportUrl': 'https://repos.test/official/manifest.json',
                  'manifest': _manifest('test.official', 'Official Streamer'),
                },
              ])),
              type: 'application/json',
            )
          : const FakeReply(503, []),
      'repos.test' => FakeReply(
          200,
          utf8.encode(jsonEncode(_manifest('test.installed', 'Installed Streamer'))),
          type: 'application/json',
        ),
      _ => route(method, uri),
    };
  });

  tearDown(() {
    Bed.http.route = route;
    Addons.list.value = const [];
    AppSettings.addons.set('[]');
  });

  Future<void> openCommunity(WidgetTester tester) async {
    await openSettings(tester, 'Addons');
    await Bed.settle(tester, rounds: 2);
    await pressOn(tester, find.widgetWithText(Pressable, 'Browse add-ons'));
    for (var i = 0; i < 30 && find.text('Community Streamer').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await Bed.settle(tester, rounds: 1);
    }
    expect(find.byType(PublicAddonsPage), findsOneWidget);
  }

  testWidgets('community catalogue loads compatible add-ons and hides unsupported/adult entries', (tester) async {
    await openCommunity(tester);
    expect(find.text('Community Streamer'), findsOneWidget);
    expect(find.text('Community Subtitles'), findsOneWidget);
    expect(find.text('Unsupported'), findsNothing);
    expect(find.text('Adult Add-on'), findsNothing);
    expect(find.text('Needs Setup'), findsOneWidget);
    expect(find.text('Configure'), findsOneWidget);
  });

  testWidgets('official catalogue loads from Stremio official index', (tester) async {
    await openCommunity(tester);
    await tester.tap(find.text('Official'));
    await Bed.settle(tester, rounds: 3);
    for (var i = 0; i < 30 && find.text('Official Streamer').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await Bed.settle(tester, rounds: 1);
    }
    expect(find.text('Official Streamer'), findsOneWidget);
    expect(find.text('Community Streamer'), findsNothing);
  });

  testWidgets('search and capability filters narrow the community catalogue', (tester) async {
    await openCommunity(tester);
    await tester.enterText(find.byType(TextField).first, 'subtitle');
    await Bed.settle(tester, rounds: 2);
    expect(find.text('Community Subtitles'), findsOneWidget);
    expect(find.text('Community Streamer'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '');
    await Bed.settle(tester, rounds: 2);
    await tester.tap(find.text('Streams'));
    await Bed.settle(tester, rounds: 2);
    expect(find.text('Community Streamer'), findsOneWidget);
    expect(find.text('Community Subtitles'), findsNothing);
  });

  testWidgets('install uses the existing MannyPlay add-on installer', (tester) async {
    await openCommunity(tester);
    final card = find.ancestor(of: find.text('Community Streamer'), matching: find.byType(Card)).first;
    await tester.tap(find.descendant(of: card, matching: find.text('Install')));
    for (var i = 0; i < 30 && Addons.list.value.where((a) => a.id == 'test.installed').isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await Bed.settle(tester, rounds: 1);
    }
    expect(Addons.list.value.any((a) => a.id == 'test.installed'), isTrue);
  });

  testWidgets('catalogue errors have a retry action', (tester) async {
    communityUp = false;
    await openSettings(tester, 'Addons');
    await Bed.settle(tester, rounds: 2);
    await pressOn(tester, find.widgetWithText(Pressable, 'Browse add-ons'));
    for (var i = 0; i < 30 && find.text('Try again').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await Bed.settle(tester, rounds: 1);
    }
    expect(find.text('Try again'), findsOneWidget);
    communityUp = true;
    await tester.tap(find.text('Try again'));
    for (var i = 0; i < 30 && find.text('Community Streamer').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await Bed.settle(tester, rounds: 1);
    }
    expect(find.text('Community Streamer'), findsOneWidget);
  });
}
