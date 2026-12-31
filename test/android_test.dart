// Downloads on Android: adding goes through a sheet, also for what other apps share.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/android/downloads.dart';
import 'package:getaload/android/shell.dart';
import 'package:getaload/core/api.dart';
import 'package:getaload/core/incoming.dart';
import 'package:getaload/core/servers.dart';
import 'package:getaload/core/settings.dart';
import 'package:getaload/shared/download_details.dart';
import 'package:getaload/shared/middle_text.dart';
import 'package:getaload/state/downloads.dart';
import 'package:getaload/state/files.dart';
import 'package:getaload/state/media.dart';
import 'package:getaload/state/phone.dart';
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
    expect(find.text('Download 3.1 MB'), findsOneWidget);
    await t.tap(find.text('notes.txt'));
    await t.pump();
    await t.tap(find.text('Download 2.1 MB'));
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

  testWidgets('the phone: what is here in Files, what is on its way in Downloads, and tapped notifications', (t) async {
    final paths = _Paths();
    PathProviderPlatform.instance = paths;
    addTearDown(() => paths.dir.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final told = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('getaload/system'), (c) async {
      told.add('${c.method} ${(c.arguments as Map?)?['path']?.toString().split(RegExp(r'[/\\]')).last ?? ''}'.trim());
      return c.method == 'openFile' ? true : null;
    });
    File('${paths.dir.path}/manual.pdf').writeAsBytesSync(List.filled(90000, 1));
    File('${paths.dir.path}/A film with a very long name that goes on and on (part 2 of 12).mkv').writeAsBytesSync([1]);
    File('${paths.dir.path}/half.mkv.part').writeAsBytesSync([1]);
    const me = Server(url: 'http://127.0.0.1:1', token: 't', name: 'Home', user: 'Maya'); // nothing answers there
    final servers = Servers(), place = Place(), phone = Phone.instance;
    await t.runAsync(() async {
      await AppSettings.instance.load();
      await servers.add(me);
      await phone.start(servers);
    });
    final downloads = Downloads(me), files = Files(downloads, place), media = Media(downloads, place);
    final film = FileEntry(name: 'half.mkv', path: '/half.mkv', size: 400);
    phone.list.add(
      Saving('1', me.url, film, '${paths.dir.path}/half.mkv', state: Saves.paused, total: 400)..done = 100,
    );
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 80));
      }
    }

    Finder named(String name) => find.byWidgetPredicate((w) => w is MiddleText && w.text == name);
    for (final (size, text) in const [(Size(320, 568), 1.0), (Size(360, 640), 2.0), (Size(800, 1280), 1.0)]) {
      t.view.physicalSize = size;
      await t.pumpWidget(
        MaterialApp(
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: ListenableBuilder(
            listenable: place,
            builder: (_, _) =>
                AndroidShell(servers: servers, place: place, downloads: downloads, files: files, media: media),
          ),
        ),
      );
      await settle();
      expect(find.text('To this phone'), findsOneWidget);
      expect(find.text('Paused · 25% · 100 B of 400 B'), findsOneWidget);
      place.go(['files']);
      await settle();
      await t.tap(find.text('On this phone'));
      await settle();
      expect(place.at, ['phone']);
      expect(named('manual.pdf'), findsOneWidget);
      expect(named('half.mkv.part'), findsNothing, reason: 'it is not here yet');
      expect(place.back(), isTrue);
      expect(place.at, ['downloads']);
      await settle();
    }

    // A tap on a notification: what it is about opens; a file nothing here shows goes to another app.
    told.clear();
    opened.value = 'phone:manual.pdf';
    await settle();
    expect(
      [place.at, told],
      [
        ['phone'],
        ['openFile manual.pdf'],
      ],
    );
    opened.value = 'phone:../../secret'; // whoever sends this: only what is in the list opens
    await settle();
    expect(told.length, 1);
    await t.longPress(named('manual.pdf'));
    await settle();
    await t.tap(find.text('Delete from this phone'));
    await settle();
    await t.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle();
    expect(named('manual.pdf'), findsNothing);
    expect(File('${paths.dir.path}/manual.pdf').existsSync(), isFalse);

    await t.pumpWidget(const SizedBox());
    phone.cancel(phone.list.single);
    files.dispose();
    media.dispose();
    downloads.dispose();
    await t.pump(const Duration(seconds: 40));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
