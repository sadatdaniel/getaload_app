// Downloads on Android: adding goes through a sheet, also for what other apps share.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/android/downloads.dart';
import 'package:getaload/core/api.dart';
import 'package:getaload/core/incoming.dart';
import 'package:getaload/core/settings.dart';
import 'package:getaload/shared/download_details.dart';
import 'package:getaload/state/downloads.dart';
import 'package:getaload/state/place.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Paths extends PathProviderPlatform {
  final dir = Directory.systemTemp.createTempSync('getaload');
  @override
  Future<String?> getDownloadsPath() async => dir.path;
}

void main() {
  testWidgets('Add opens a sheet; a shared video shows its options at once, a shared torrent what is inside', (
    t,
  ) async {
    final paths = _Paths();
    PathProviderPlatform.instance = paths;
    addTearDown(() => paths.dir.deleteSync(recursive: true));
    HttpOverrides.global = null; // real requests, to this computer only
    SharedPreferences.setMockInitialValues({});
    final asked = <String>[];
    late HttpServer server;
    await t.runAsync(() async {
      await AppSettings.instance.load();
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((r) async {
        final body = await utf8.decoder.bind(r).join();
        Object? out;
        if (r.uri.path == '/v1/probe') {
          out = body.contains('torrent')
              ? {
                  'kind': 'torrent',
                  'name': 'Trip',
                  'size': 3 << 20,
                  'files': [
                    {'path': 'Trip/film.mkv', 'length': 2 << 20, 'completed': 0, 'priority': 'normal'},
                    {'path': 'Trip/notes.txt', 'length': 1 << 20, 'completed': 0, 'priority': 'normal'},
                  ],
                }
              : {
                  'kind': 'video',
                  'video': {'title': 'Lecture 4', 'formats': [], 'subtitles': []},
                };
        } else if (r.method == 'POST') {
          asked.add(body);
          out = {'id': 'new'};
        } else if (r.uri.path == '/v1/jobs') {
          out = [];
        } else {
          r.response.statusCode = 404;
        }
        r.response.write(jsonEncode(out ?? {}));
        await r.response.close();
      });
    });
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final place = Place();
    final downloads = Downloads(Server(url: 'http://127.0.0.1:${server.port}', token: 't', name: 'Home', user: 'Maya'))
      ..start();
    await t.pumpWidget(
      MaterialApp(
        home: AndroidDownloads(downloads: downloads, place: place),
      ),
    );
    await settle();
    expect(find.textContaining('Tap Add'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await t.tap(find.text('Add'));
    await settle();
    expect(find.byType(TextField), findsOneWidget);
    await t.tap(find.byTooltip('Close'));
    await settle();

    shared.value = (links: 'https://video.test/watch?v=4', torrent: null);
    await settle();
    expect(find.text('Lecture 4'), findsOneWidget);
    expect(asked, isEmpty, reason: 'nothing is downloaded before the person says so');
    await t.tap(find.text('Download').last);
    await settle();
    expect(asked.single, contains('"format":"best"'));
    expect(find.byType(TextField), findsNothing, reason: 'the sheet is gone when all was added');

    asked.clear();
    shared.value = (links: '', torrent: ('trip.torrent', utf8.encode('d4:info')));
    await settle();
    expect((find.text('Trip').evaluate().length, find.text('All 2 files').evaluate().length), (1, 1));
    expect(find.text('Download 3.0 MiB'), findsOneWidget);
    await t.tap(find.text('notes.txt'));
    await t.pump();
    await t.tap(find.text('Download 2.0 MiB'));
    await settle();
    expect(jsonDecode(asked.single)['skip'], [1]);

    // Details are a page of their own; a download that is gone says so.
    await t.pumpWidget(
      MaterialApp(
        home: DownloadPage(downloads: downloads, place: place, id: 'gone'),
      ),
    );
    await settle();
    expect(find.text("This download isn't in the list any more."), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    downloads.dispose();
    await t.runAsync(() => server.close(force: true));
    await t.pump(const Duration(seconds: 40));
  });
}
