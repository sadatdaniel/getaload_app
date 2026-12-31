// Saving files to the phone: going on where it stopped, a broken connection, ending the app, signing out.
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/api.dart';
import 'package:getaload/core/incoming.dart';
import 'package:getaload/core/servers.dart';
import 'package:getaload/core/settings.dart';
import 'package:getaload/state/phone.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Paths extends PathProviderPlatform {
  final String dir;
  _Paths(this.dir);
  @override
  Future<String?> getDownloadsPath() async => dir;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final random = Random(3);
  Uint8List bytes() => Uint8List.fromList(List.generate(400000, (_) => random.nextInt(256)));
  late Uint8List film;
  late DateTime changed; // when the file on the server was
  late Directory dir;
  late HttpServer server;
  late Servers servers;
  late Server me;
  late List<String> asked, told; // of the server, and of Android
  int? breakAt; // closes the connection after so many bytes of an answer
  var hold = false; // sends half, then nothing more

  setUp(() async {
    HttpOverrides.global = null; // real requests, to this computer only
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await AppSettings.instance.load();
    dir = Directory.systemTemp.createTempSync('getaload');
    PathProviderPlatform.instance = _Paths(dir.path);
    Phone.waits = List.filled(3, const Duration(milliseconds: 30));
    film = bytes();
    changed = DateTime.utc(2026, 12, 1, 10);
    asked = [];
    told = [];
    breakAt = null;
    hold = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('getaload/system'),
      (c) async {
        told.add(c.method);
        return null;
      },
    );
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((r) async {
      final range = r.headers.value('range'), same = r.headers.value('if-range') == HttpDate.format(changed);
      asked.add('${r.uri.pathSegments.last} ${range ?? 'all'}');
      if (r.uri.path.contains('gone')) {
        r.response.statusCode = 404;
        return r.response.close();
      }
      final from = range != null && same ? int.parse(range.split('=')[1].replaceAll('-', '')) : 0;
      r.response
        ..statusCode = from > 0 ? 206 : 200
        ..contentLength = film.length - from
        ..headers.set('last-modified', HttpDate.format(changed));
      final part = film.sublist(from);
      if (breakAt case final n?) {
        final s = await r.response.detachSocket();
        s.add(part.sublist(0, n));
        await s.flush();
        return s.destroy();
      }
      if (hold) {
        r.response.add(part.sublist(0, part.length ~/ 2));
        await r.response.flush();
        return; // stays open
      }
      r.response.add(part);
      await r.response.close();
    });
    servers = Servers();
    me = Server(url: 'http://127.0.0.1:${server.port}', token: 't', name: 'Home', user: 'Maya');
    await servers.add(me);
  });

  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 1500 && !ok(); i++) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    expect(ok(), isTrue, reason: '$asked $told ${dir.listSync()}');
  }

  FileEntry file(String name) => FileEntry(name: name, path: '/$name', size: film.length);
  File here(String name) => File('${dir.path}/$name');

  test('a file arrives whole, a second one of the same name beside it, and Android is told when all is done', () async {
    final p = Phone();
    final saved = <String>[];
    p.onSaved = (s) => saved.add(s.target.split(RegExp(r'[/\\]')).last);
    await p.start(servers);
    await p.save(me, [file('film.mkv'), file('film.mkv')]);
    await until(() => saved.length == 2 && told.last == 'rest');
    expect(p.list, isEmpty);
    expect(here('film.mkv').readAsBytesSync(), film);
    expect(here('film (1).mkv').readAsBytesSync(), film);
    expect(saved.toSet(), {'film.mkv', 'film (1).mkv'});
    expect(p.files.length, 2);
    expect(told, containsAllInOrder(['askToNotify', 'work', 'rest']));
  });

  test('a broken connection is tried again and goes on where it stopped', () async {
    final p = Phone();
    await p.start(servers);
    breakAt = 100000;
    await p.save(me, [file('film.mkv')]);
    await until(() => asked.length == 2);
    breakAt = null;
    await until(() => p.list.isEmpty);
    expect(here('film.mkv').readAsBytesSync(), film);
    expect(asked.first, 'film.mkv all');
    expect(asked.skip(1), everyElement(startsWith('film.mkv bytes=')));

    // Never back: given up after the last try, with a way to try again.
    await server.close(force: true);
    await p.save(me, [file('other.mkv')]);
    await until(() => p.list.single.state == Saves.failed);
    expect(p.list.single.row.status, "Can't reach your server.");
    p.cancel(p.list.single);
  });

  test('paused, the app ended, started again: it goes on; a file that changed meanwhile starts over', () async {
    var p = Phone();
    await p.start(servers);
    hold = true;
    await p.save(me, [file('film.mkv')]);
    await until(() => p.list.single.done > 0);
    onWork!('pause'); // from the notification
    expect(p.list.single.row.status, startsWith('Paused · '));
    await until(() => told.contains('notify') && told.last == 'rest');
    await Future.delayed(const Duration(milliseconds: 200)); // the connection is closed at once
    final had = here('film.mkv.part').lengthSync();
    hold = false;

    p = Phone(); // the app was started again
    await p.start(servers);
    final s = p.list.single;
    expect([s.state, s.done], [Saves.paused, had]);
    asked.clear();
    p.resume(s);
    await until(() => p.list.isEmpty);
    expect(asked, ['film.mkv bytes=$had-']);
    expect(here('film.mkv').readAsBytesSync(), film);

    here('film.mkv').deleteSync();
    hold = true;
    await p.save(me, [file('film.mkv')]);
    await until(() => p.list.single.done > 0);
    p.pause(p.list.single);
    hold = false;
    film = bytes();
    changed = changed.add(const Duration(hours: 1));
    p = Phone();
    await p.start(servers);
    p.resume(p.list.single);
    await until(() => p.list.isEmpty);
    expect(here('film.mkv').readAsBytesSync(), film, reason: 'nothing of the old one is left in it');
  });

  test('without a network it waits, and goes on when Android says so', () async {
    final p = Phone();
    await p.start(servers);
    hold = true;
    await p.save(me, [file('film.mkv'), file('other.mkv')]);
    await until(() => p.list.every((s) => s.done > 0));
    onWork!('wait');
    expect([for (final s in p.list) s.row.status], everyElement('Waiting for the network.'));
    asked.clear();
    await Future.delayed(const Duration(milliseconds: 200));
    expect(asked, isEmpty, reason: 'no use trying');
    hold = false;
    onWork!('go');
    await until(() => p.list.isEmpty);
    expect(here('film.mkv').readAsBytesSync(), film);
    expect(asked, everyElement(contains(' bytes=')));
  });

  test('what is not there any more says so; signing out leaves nothing', () async {
    final p = Phone();
    await p.start(servers);
    await p.save(me, [file('gone.mkv')]);
    await until(() => p.list.single.state == Saves.failed);
    expect(p.list.single.row.status, "It isn't on the server any more.");
    hold = true;
    await p.save(me, [file('film.mkv')]);
    await until(() => p.list.last.done > 0);
    await servers.signOut(me.url);
    expect(p.list, isEmpty);
    expect(AppSettings.instance.saving, isEmpty);
    await until(() => dir.listSync().isEmpty);
  });
}
