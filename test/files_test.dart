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
  Map<String, FileEntry>? bin; // by id; null: a server without a trash

  setUp(() {
    watchPresses();
    free = 500e9;
    bin = null;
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
      if (r.uri.path == '/v1/fs/usage') {
        out = {'free': free, 'total': 1e12, if (bin != null) 'trash': bin!.values.fold<int>(0, (n, e) => n + e.size)};
      }
      if (r.uri.path == '/v1/trash' && r.method == 'GET') {
        out = {
          'days': 7,
          'items': [
            for (final MapEntry(key: id, value: e) in bin!.entries)
              {...e.toJson(), 'id': id, 'deletedAt': '2026-12-30T12:00:00Z'},
          ],
        };
      }
      if (r.uri.path == '/v1/trash/restore') {
        final id = jsonDecode(body)['id'] as String, e = bin!.remove(id)!;
        disk[e.path] = e;
        asked.add('restore $id');
        out = {'path': e.path};
      }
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
      if (r.method == 'DELETE' && r.uri.path == '/v1/trash') {
        final id = r.uri.queryParameters['id'];
        id == null ? bin!.clear() : bin!.remove(id);
        asked.add('empty ${id ?? 'all'}');
        out = {};
      }
      if (r.method == 'DELETE' && r.uri.path == '/v1/fs') {
        final path = r.uri.queryParameters['path']!;
        final forever = bin == null || r.uri.queryParameters['forever'] == 'true';
        asked.add('delete $path${forever ? ' for good' : ''}');
        if (!forever && path == '/Backup') {
          r.response.statusCode = 422;
          out = {'detail': "this can't go to the trash: invalid cross-device link"};
        } else {
          final e = disk.remove(path)!, id = 'id${bin?.length ?? 0}';
          if (!forever) bin![id] = e;
          out = {'trash': forever ? '' : id};
        }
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

  testWidgets('the search a magnifier or "/" opens takes the keyboard from the list', (t) async {
    await show(t, const Size(420, 800));
    files.selection.focus.requestFocus();
    await t.pump();
    files.query = '';
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    await end(t);
  });

  testWidgets('deleting goes to the trash without asking, and can be taken back there', (t) async {
    bin = {};
    await show(t, const Size(1000, 800));
    files.selection.choose('/film 10.mkv');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await settle(t);
    expect(find.byType(AlertDialog), findsNothing);
    expect(asked, ['delete /film 10.mkv']);
    expect(find.text('6 items · 500 GB free on the server · 3.0 GB in the trash'), findsOneWidget);
    await t.tap(find.text('Undo'));
    await settle(t);
    expect(names(), contains('film 10.mkv'));

    // The same from the trash itself.
    files.selection.choose('/film 10.mkv');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await settle(t);
    await t.tap(find.byTooltip('Trash'));
    await settle(t);
    expect(find.textContaining('stay here for 7 days'), findsOneWidget);
    expect(find.textContaining('3.0 GB · '), findsOneWidget);
    await t.tap(find.byTooltip('Put back'));
    await settle(t);
    expect(names(), contains('film 10.mkv'));
    expect(find.textContaining('Nothing in it.'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape); // although the button that had the keyboard is gone
    await settle(t);
    expect(find.textContaining('Nothing in it.'), findsNothing);

    // Emptying it is final, so that asks.
    asked.clear();
    files.selection.choose('/notes.txt');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await settle(t);
    await t.tap(find.byTooltip('Trash'));
    await settle(t);
    await t.tap(find.text('Empty the trash (500 B)'));
    await settle(t);
    await t.tap(find.widgetWithText(TextButton, 'Cancel'));
    await settle(t);
    expect(bin, hasLength(1));
    await t.tap(find.text('Empty the trash (500 B)'));
    await settle(t);
    await t.tap(find.widgetWithText(FilledButton, 'Empty the trash'));
    await settle(t);
    expect(bin, isEmpty);
    expect(asked, ['delete /notes.txt', 'empty all']);
    await end(t);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('for good only after asking: Shift+Del, and what the trash can not take', (t) async {
    bin = {};
    await show(t, const Size(1000, 800));
    files.selection.choose('/notes.txt');
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(t);
    expect(find.text('Delete notes.txt for good?'), findsOneWidget);
    expect(asked, isEmpty);
    await t.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(t);
    expect(asked, ['delete /notes.txt for good']);
    expect(bin, isEmpty);

    asked.clear();
    files.selection.choose('/Backup');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await settle(t);
    expect(find.textContaining('no room for it in the trash'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Cancel'));
    await settle(t);
    expect(asked, ['delete /Backup']);
    expect(names(), contains('Backup'));
    await end(t);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a phone has the trash in the menu of the folder; it counts as free space', (t) async {
    bin = {'old': entry('old.mkv', size: 60000000000)};
    free = 3e9;
    await show(t, const Size(360, 640), phone: true);
    expect(find.textContaining('nearly full'), findsNothing);
    await t.tap(find.descendant(of: find.byType(AppBar), matching: find.byTooltip('More')));
    await settle(t, seconds: 1);
    await t.tap(find.text('Trash'));
    await settle(t, seconds: 1);
    expect(find.text('Empty the trash (60.0 GB)'), findsOneWidget);
    expect(t.takeException(), isNull);
    await end(t);
  });

  testWidgets('the trash fits small windows and large text', (t) async {
    for (final (size, text) in const [
      (Size(320, 568), 1.0),
      (Size(320, 568), 2.0),
      (Size(640, 340), 1.3),
      (Size(700, 500), 2.0),
    ]) {
      bin = {
        for (var i = 0; i < 12; i++)
          'id$i': entry(
            'Lecture recording - Introduction to Distributed Systems (part $i of 12) [1080p].mp4',
            size: 1200,
          ),
      };
      await show(t, size, text: text);
      files.selection.clear();
      await t.tap(find.byTooltip('Trash'));
      await settle(t, seconds: 1);
      expect(find.textContaining('Empty the trash ('), findsOneWidget, reason: '$size $text');
      expect(t.takeException(), isNull, reason: '$size $text');
      await end(t);
    }
  });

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
    expect(asked, ['delete /film 2.mkv for good'], reason: 'this server has no trash, so it asked first');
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
