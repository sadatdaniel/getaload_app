// The whole app without a server: it shows what it saved.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/api.dart';
import 'package:getaload/main.dart';
import 'package:getaload/core/servers.dart';
import 'package:getaload/core/settings.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The phone's download folder, for the "On this phone" page.
class _Paths extends PathProviderPlatform {
  final dir = Directory.systemTemp.createTempSync('getaload').path;
  @override
  Future<String?> getDownloadsPath() async => dir;
}

// Nothing answers on these addresses: the app shows what it saved.
const home = Server(url: 'http://127.0.0.1:1', token: 'maya-token', name: 'Home', user: 'Maya', adminKey: 'key');
const other = Server(url: 'http://127.0.0.1:2', token: 'other-token', name: 'Cabin', user: 'Maya');

/// A device Maya has used: signed in to two servers, with saved lists and something half watched on each.
Future<(Servers, SharedPreferences)> used() async {
  Api.refused.value = null;
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});
  await AppSettings.instance.load();
  final servers = Servers();
  for (final s in [other, home]) {
    await servers.add(s);
    await AppSettings.instance.saveList('${s.url}|Maya|files|null|/', [
      {'name': 'Private folder', 'path': '/Private folder', 'dir': true},
    ]);
    final film = {
      'id': 'server:${s.url}::/Private film.mkv',
      'title': 'Private film',
      'url': '',
      'source': {'server': s.url, 'path': '/Private film.mkv', 'archive': ''},
    };
    await AppSettings.instance.touchRecent(film, const Duration(minutes: 9), const Duration(hours: 1));
    await AppSettings.instance.savePosition('${film['id']}', const Duration(minutes: 9), const Duration(hours: 1));
  }
  return (servers, await SharedPreferences.getInstance());
}

String left(SharedPreferences p, Server s) =>
    [for (final k in p.getKeys()) '$k=${p.get(k)}'].where((e) => e.contains(s.url)).join('\n');

void main() {
  final paths = _Paths();
  PathProviderPlatform.instance = paths;
  tearDownAll(() => Directory(paths.dir).deleteSync(recursive: true));

  test('signing out leaves nothing of the person, on that server only', () async {
    final (servers, prefs) = await used();
    expect(left(prefs, home), contains('Private folder'));
    await servers.signOut(home.url);
    final s = servers.current!;
    expect((s.url, s.token, s.adminKey), (home.url, '', 'key'), reason: 'the server itself stays known');
    expect(left(prefs, home), isNot(contains('Private')));
    expect(left(prefs, other), allOf(contains('Private folder'), contains('Private film')));
    await servers.signOut(home.url, control: true);
    expect(servers.current!.adminKey, '');
  });

  testWidgets('the sign-in page takes the place of the app, also when the server signed the device out', (
    tester,
  ) async {
    late Servers servers;
    late SharedPreferences prefs;
    await tester.runAsync(() async => (servers, prefs) = await used());
    await tester.pumpWidget(App(servers: servers));
    await tester.pump();
    expect(find.text('Files'), findsOneWidget);
    // A page is open above the app, as when a topic of Settings is shown on a phone.
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Private folder'))));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Private folder'), findsOneWidget);

    Api.refused.value = home.token;
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Private folder'), findsNothing);
    expect(find.text('Files'), findsNothing);
    expect(nav.canPop(), isFalse, reason: 'Back must not bring the person\'s pages back');
    expect(left(prefs, home), isNot(contains('Private')));

    // Signing in again shows the app; the old refusal no longer counts.
    await tester.runAsync(() => servers.add(home.copyWith(token: 'new-token')));
    await tester.pump();
    expect(find.text('Files'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20)); // let retry timers of the closed pages run out
  });

  testWidgets('Back belongs to the page that is shown: a folder up, then Downloads, then out of the app', (
    tester,
  ) async {
    late Servers servers;
    await tester.runAsync(() async => (servers, _) = await used());
    await tester.pumpWidget(App(servers: servers));
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    int tab() => tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;
    Finder inPath(String name) => find.widgetWithText(ActionChip, name);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    await settle();
    await tester.tap(find.text('Files'));
    await settle();
    await tester.tap(find.text('Private folder'));
    await settle();
    expect(inPath('Private folder'), findsOneWidget);

    // On another page Back leaves the folder alone, and goes to Downloads.
    await tester.tap(find.text('Settings'));
    await settle();
    await tester.binding.handlePopRoute();
    await settle();
    expect(tab(), 0);

    await tester.tap(find.text('Files'));
    await settle();
    expect(inPath('Private folder'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle();
    expect((tab(), inPath('Private folder').evaluate().length), (1, 0));
    await tester.binding.handlePopRoute();
    await settle();
    expect(tab(), 0);
    expect(await tester.binding.handlePopRoute(), isFalse, reason: 'the next Back leaves the app');
    await tester.binding.setSurfaceSize(null);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
  });
}
