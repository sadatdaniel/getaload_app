// The Files page against a small server on this computer.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/android/top_bars.dart';
import 'package:getaload/core/api.dart';
import 'package:getaload/core/servers.dart';
import 'package:getaload/core/settings.dart';
import 'package:getaload/shared/files.dart';
import 'package:getaload/shared/middle_text.dart';
import 'package:getaload/shared/strips.dart';
import 'package:getaload/shared/theme.dart';
import 'package:getaload/shared/ui.dart';
import 'package:getaload/state/downloads.dart';
import 'package:getaload/state/files.dart';
import 'package:getaload/state/place.dart';
import 'package:shared_preferences/shared_preferences.dart';

FileEntry entry(String name, {bool dir = false, int size = 0, int day = 1}) =>
    FileEntry(name: name, path: '/$name', dir: dir, size: size, modTime: DateTime(2026, 11, day, 12));

void main() {
  late HttpServer server;
  late Map<String, FileEntry> disk; // by path
  late List<String> asked;
  late Files files;
  late Downloads downloads;
  late Place place;
  late Server me;
  num free = 500e9;

  setUp(() {
    watchPresses();
    free = 500e9;
    disk = {
      for (final e in [
        entry('Series', dir: true, day: 5),
        entry('Backup', dir: true, day: 20),
        entry('film 10.mkv', size: 3000000000, day: 3),
        entry('film 2.mkv', size: 1000000, day: 9),
        entry('notes.txt', size: 500, day: 30),
        entry('Lecture recording - Introduction to Distributed Systems (part 1 of 12).mp4', size: 7, day: 2),
        entry('Lecture recording - Introduction to Distributed Systems (part 2 of 12).mp4', size: 8, day: 2),
      ])
        e.path: e,
    };
  });

  Future<void> start() async {
    asked = [];
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((r) async {
      final body = await utf8.decoder.bind(r).join();
      Object? out;
      if (r.uri.path == '/v1/fs' && r.method == 'GET') {
        out = [
          for (final e in disk.values)
            if (parentOf(e.path) == r.uri.queryParameters['path']) e.toJson(),
        ];
      }
      if (r.uri.path == '/v1/fs/usage') out = {'free': free, 'total': 1e12};
      if (r.uri.path == '/v1/fs/largest') out = [disk['/film 10.mkv']!.toJson()];
      if (r.uri.path == '/v1/jobs') {
        out = [
          {'id': 'j', 'kind': 'web', 'state': 'downloading', 'path': 'film 2.mkv', 'done': 62, 'total': 100},
        ];
      }
      if (r.uri.path == '/v1/prefs') out = {};
      if (r.uri.path == '/v1/fs/move') {
        final {'from': from, 'to': to} = (jsonDecode(body) as Map).cast<String, String>();
        asked.add('$from > $to');
        if (disk.containsKey(to)) {
          r.response.statusCode = 409;
          out = {'detail': 'there is already a file with this name'};
        } else {
          final e = disk.remove(from)!;
          disk[to] = FileEntry(name: to.split('/').last, path: to, dir: e.dir, size: e.size, modTime: e.modTime);
          out = {};
        }
      }
      if (r.uri.path == '/v1/fs/mkdir') {
        final path = jsonDecode(body)['path'] as String;
        disk[path] = FileEntry(name: path.split('/').last, path: path, dir: true, modTime: DateTime(2026, 12));
        out = {};
      }
      if (r.method == 'DELETE') {
        disk.remove(r.uri.queryParameters['path']);
        asked.add('delete ${r.uri.queryParameters['path']}');
        out = {};
      }
      if (out == null) r.response.statusCode = 404;
      r.response.write(jsonEncode(out ?? {}));
      await r.response.close();
    });
  }

  Future<void> settle(WidgetTester t, {int seconds = 0}) async {
    await t.pump(Duration(seconds: seconds));
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> show(WidgetTester t, Size size, {bool phone = false, double text = 1}) async {
    HttpOverrides.global = null; // real requests, to this computer only
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await t.runAsync(() async {
      await AppSettings.instance.load();
      await start();
    });
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    me = Server(url: 'http://127.0.0.1:${server.port}', token: 't', name: 'Home', user: 'Maya');
    place = Place()..go(['files']);
    downloads = Downloads(me)..start();
    files = Files(downloads, place)..start();
    final servers = Servers();
    await t.runAsync(() => servers.add(me));
    await t.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.light),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: Scaffold(
          appBar: phone
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(56),
                  child: FilesBar(files: files, servers: servers, place: place),
                )
              : null,
          body: FilesPage(files: files, place: place, bare: phone),
        ),
      ),
    );
    await settle(t);
  }

  Future<void> end(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    files.dispose();
    downloads.dispose();
    await t.runAsync(() => server.close(force: true));
    await t.pump(const Duration(seconds: 20));
  }

  List<String> names() => [for (final e in files.shown!) e.name.split(' - ').last];
  Finder named(String name) => find.byWidgetPredicate((w) => w is MiddleText && w.text == name);

  test('the order: by name folders come first, by size last, by date all together', () {
    final es = [entry('b', dir: true, day: 3), entry('a 10', size: 1, day: 9), entry('a 9', size: 5, day: 1)];
    List<String> by(SortBy s, bool down) => [
      for (final e in [...es]..sort((a, b) => Files.inOrder(a, b, s, down))) e.name,
    ];
    expect(by(SortBy.name, false), ['b', 'a 9', 'a 10']);
    expect(by(SortBy.name, true), ['b', 'a 10', 'a 9']);
    expect(by(SortBy.size, true), ['a 9', 'a 10', 'b']);
    expect(by(SortBy.size, false), ['a 10', 'a 9', 'b']);
    expect(by(SortBy.modified, true), ['a 10', 'b', 'a 9']);
  });

  testWidgets('wide: a table that sorts, searches, and says what is still arriving', (t) async {
    await show(t, const Size(1000, 800));
    expect(names().take(4), ['Backup', 'Series', 'film 2.mkv', 'film 10.mkv']);
    expect(find.text('Downloading 62%'), findsOneWidget);
    expect(find.text('3.0 GB'), findsOneWidget);
    expect(find.text('7 items · 500 GB free on the server'), findsOneWidget);
    await t.tap(find.text('Modified'));
    await t.pump();
    expect(names().take(3), ['notes.txt', 'Backup', 'film 2.mkv'], reason: 'the newest first');
    await t.tap(find.text('Size'));
    await t.pump();
    expect((names().first, names().last), ('film 10.mkv', 'Series'));
    await t.enterText(find.byType(TextField), 'FILM');
    await t.pump();
    expect(names(), ['film 10.mkv', 'film 2.mkv']);
    await t.enterText(find.byType(TextField), 'nowhere');
    await t.pump();
    expect(find.text('Nothing in this folder is called “nowhere”.'), findsOneWidget);
    await t.tap(find.byTooltip('Clear search'));
    await t.pump();
    expect(names().length, 7);

    // The end of a long name stays readable, and tells the two apart.
    final short = [for (final w in t.widgetList<Text>(find.textContaining('…'))) w.data!];
    expect({for (final s in short) s.split('…').last}, {'(part 1 of 12).mp4', '(part 2 of 12).mp4'});
    await end(t);
  });

  testWidgets('with a mouse: the bar takes the place of the headings, so a double-click still hits its row', (t) async {
    await show(t, const Size(1000, 800));
    final row = named('Series'), at = t.getCenter(row);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(at);
    await t.pump();
    await mouse.down(at);
    await mouse.up();
    await t.pump();
    expect((t.getCenter(row), find.text('1 selected').evaluate().length), (at, 1));
    expect(find.text('Modified'), findsNothing);
    await mouse.down(at);
    await mouse.up();
    await settle(t);
    expect(place.at, ['files', 'Series']);
    await end(t);
  });

  testWidgets('moving and renaming can be undone; a name that is taken is said', (t) async {
    await show(t, const Size(1000, 800));
    files.selection.choose('/film 2.mkv');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.f2);
    await settle(t);
    final field = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    expect(t.widget<TextField>(field).controller!.selection.end, 'film 2'.length, reason: 'the ending is not marked');
    await t.enterText(field, 'film 3.mkv');
    await t.tap(find.widgetWithText(FilledButton, 'Rename'));
    await settle(t);
    expect(names(), contains('film 3.mkv'));
    await t.tap(find.text('Undo'));
    await settle(t);
    expect(names(), contains('film 2.mkv'));
    expect(asked, ['/film 2.mkv > /film 3.mkv', '/film 3.mkv > /film 2.mkv']);

    asked.clear();
    late Moved m;
    files.move([disk['/notes.txt']!, disk['/film 2.mkv']!], '/Series').then((r) => m = r);
    await settle(t);
    expect([m.failed.length, m.done.length], [0, 2]);
    files.relocate([('/Backup', '/Backup/x'), ('/film 10.mkv', '/Series')]).then((r) => m = r);
    await settle(t);
    expect([m.failed.length, m.done.length], [2, 0], reason: 'into itself, and where something has that name');
    expect(disk.keys, containsAll(['/Backup', '/film 10.mkv', '/Series/notes.txt']));
    await end(t);
  });

  testWidgets('a new folder is pointed at; what is cut is paler; a paste moves it', (t) async {
    await show(t, const Size(1000, 800));
    await t.tap(find.text('New folder'));
    await settle(t);
    await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Trips');
    await t.testTextInput.receiveAction(TextInputAction.done); // Enter
    await settle(t);
    expect(files.selection.chosen, {'/Trips'});
    files.selection.choose('/notes.txt');
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyX);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(find.ancestor(of: named('notes.txt'), matching: find.byType(Opacity)), findsOneWidget);
    place.go(['files', 'Trips']);
    await settle(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(t);
    expect(
      [asked, files.clip],
      [
        ['/notes.txt > /Trips/notes.txt'],
        isEmpty,
      ],
    );
    await end(t);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a nearly full server says so, and leads to the largest files', (t) async {
    free = 3e9;
    await show(t, const Size(400, 800));
    expect(find.textContaining('nearly full: 3.0 GB free'), findsOneWidget);
    expect(find.byType(ServerStrips), findsOneWidget);
    await t.tap(find.text('Largest files'));
    await settle(t);
    await t.tap(find.descendant(of: find.byType(ListTile), matching: named('film 10.mkv')));
    await settle(t);
    expect(
      [place.at, files.selection.chosen],
      [
        ['files'],
        {'/film 10.mkv'},
      ],
    );
    await end(t);
  });

  testWidgets('a phone: long press chooses, the top bar deletes, Back only ends the choosing', (t) async {
    await show(t, const Size(360, 640), phone: true);
    expect(find.text('Files'), findsOneWidget);
    await t.longPress(named('film 2.mkv'));
    await t.pump();
    await t.tap(named('film 10.mkv'));
    await t.pump();
    expect(find.text('2 selected'), findsOneWidget);
    expect(files.close(), isTrue);
    await t.pump();
    expect((find.text('Files').evaluate().length, files.close()), (1, false));

    await t.longPress(named('film 2.mkv'));
    await t.pump();
    await t.tap(find.byTooltip('Delete'));
    await settle(t);
    await t.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(t);
    expect(asked, ['delete /film 2.mkv']);
    expect(find.text('Files'), findsOneWidget);

    await t.tap(find.byTooltip('Search this folder'));
    await t.pump();
    await t.enterText(find.byType(TextField), 'notes');
    await t.pump();
    expect(names(), ['notes.txt']);
    expect(files.close(), isTrue);
    await t.pump();
    await t.tap(named('Series'));
    await settle(t);
    expect((find.text('Series').evaluate().length, find.text('This folder is empty.').evaluate().length), (1, 1));
    await t.tap(find.byType(BackButton));
    await settle(t);
    expect(place.at, ['files']);
    await end(t);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('nothing is cut off in small windows and with large text, as list, cards and while choosing', (t) async {
    for (final (size, text) in const [
      (Size(320, 568), 1.0),
      (Size(360, 640), 2.0),
      (Size(640, 360), 1.5),
      (Size(900, 600), 2.0),
      (Size(1366, 768), 1.0),
    ]) {
      await show(t, size, text: text);
      for (final grid in [false, true]) {
        files.grid = grid;
        files.selection.clear();
        await t.pump();
        expect(t.takeException(), isNull, reason: '$size $text cards: $grid');
        files.selection.pick('/film 2.mkv');
        await t.pump();
        expect(t.takeException(), isNull, reason: '$size $text cards: $grid, choosing');
      }
      await end(t);
    }
  });
}
