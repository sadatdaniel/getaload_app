// Finding subtitles: every one the person takes stays, until they delete it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/api.dart';
import 'package:getaload/core/settings.dart';
import 'package:getaload/shared/subtitles.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final playing in [true, false]) {
    testWidgets(playing ? 'in the player: used one after another, all kept' : 'from a menu: several are saved', (
      t,
    ) async {
      HttpOverrides.global = null; // real requests, to this computer only
      SharedPreferences.setMockInitialValues({'subtitleLanguage': 'en'});
      final asked = <String>[], shown = <String>[], dropped = <String>[];
      late HttpServer server;
      await t.runAsync(() async {
        await AppSettings.instance.load();
        server = await HttpServer.bind('127.0.0.1', 0);
        server.listen((r) async {
          final body = await utf8.decoder.bind(r).join();
          final Object out;
          if (r.uri.path == '/v1/subtitles/titles') {
            out = {
              'guess': {'name': 'Film'},
              'titles': [
                {'id': 'tt1', 'type': 'movie', 'name': 'Film', 'year': '2026'},
              ],
              'exact': true,
            };
          } else if (r.uri.path == '/v1/subtitles') {
            out = [
              for (final n in ['a', 'b', 'c']) {'url': 'http://subs.test/$n.srt', 'lang': 'eng', 'addon': n},
            ];
          } else {
            asked.add('${r.method} ${r.uri.queryParameters['path'] ?? jsonDecode(body)['url']}');
            out = {'path': '/Film.en${asked.length > 1 ? '.${asked.length}' : ''}.srt'};
          }
          r.response.write(jsonEncode(out));
          await r.response.close();
        });
      });
      final api = Api(Server(url: 'http://127.0.0.1:${server.port}', token: 't', name: 'x', user: 'Maya'));
      late BuildContext page;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              page = c;
              return const Scaffold();
            },
          ),
        ),
      );
      findSubtitles(
        page,
        api,
        '/Film.mkv',
        show: playing ? (p) async => shown.add(p) : null,
        drop: playing ? (p) async => dropped.add(p) : null,
      );
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
          await t.pump(const Duration(milliseconds: 60));
        }
      }

      await settle();
      final take = find.text(playing ? 'Use' : 'Save');
      expect(take, findsNWidgets(3));
      await t.tap(take.first);
      await settle();
      await t.tap(take.at(playing ? 0 : 1));
      await settle();
      expect(asked, ['POST http://subs.test/a.srt', 'POST http://subs.test/${playing ? 'b' : 'c'}.srt']);
      if (playing) {
        expect(shown, ['/Film.en.srt', '/Film.en.2.srt']);
        await t.tap(find.text('Use').first); // back to the first one: it is there already
        await settle();
        expect((shown.last, asked.length), ('/Film.en.srt', 2));
      }
      await t.tap(find.byTooltip('Delete this one').first);
      await settle();
      expect(asked.last, 'DELETE /Film.en.srt');
      expect(dropped, playing ? ['/Film.en.srt'] : isEmpty);
      await t.pumpWidget(const SizedBox());
      api.close();
      await t.runAsync(() => server.close(force: true));
      await t.pump(const Duration(seconds: 20));
    });
  }
}
