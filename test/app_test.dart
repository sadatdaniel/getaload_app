// The whole app without a server: it shows what it saved.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/api.dart';
import 'package:getaload/main.dart';
import 'package:getaload/core/servers.dart';
import 'package:getaload/core/settings.dart';
import 'package:getaload/shared/place_link.dart';
import 'package:getaload/state/downloads.dart';
import 'package:getaload/state/files.dart';
import 'package:getaload/state/media.dart';
import 'package:getaload/state/place.dart';
import 'package:getaload/web/shell.dart';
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

void window(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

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
    await tester.pump(const Duration(milliseconds: 100));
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
    Finder inPath(String name) => find.widgetWithText(AppBar, name);
    window(tester, const Size(400, 800));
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
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('every window gets the frame that fits, and turning a phone keeps the open folder', (tester) async {
    late Servers servers;
    await tester.runAsync(() async => (servers, _) = await used());
    window(tester, const Size(400, 800));
    await tester.pumpWidget(App(servers: servers));
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    await tester.tap(find.text('Files'));
    await settle();
    await tester.tap(find.text('Private folder'));
    await settle();
    for (final (size, bar, rail) in const [
      (Size(400, 800), 1, 0), // a phone
      (Size(800, 360), 0, 1), // held sideways
      (Size(800, 1280), 0, 1), // a tablet
      (Size(400, 800), 1, 0),
    ]) {
      window(tester, size);
      await settle();
      expect(find.byType(NavigationBar), findsNWidgets(bar), reason: '$size');
      expect(find.byType(NavigationRail), findsNWidgets(rail), reason: '$size');
      expect(find.widgetWithText(bar == 1 ? AppBar : PlaceLink, 'Private folder'), findsOneWidget, reason: '$size');
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('the web: links with addresses, the person at the top right, no other servers', (tester) async {
    late Servers servers;
    await tester.runAsync(() async => (servers, _) = await used());
    window(tester, const Size(1280, 800));
    final handle = tester.ensureSemantics();
    final place = Place()..go(['files', 'Series', 'Season 1']);
    final downloads = Downloads(servers.current!);
    final files = Files(downloads, place), media = Media(downloads, place);
    addTearDown(() {
      files.dispose();
      media.dispose();
      downloads.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: WebShell(servers: servers, place: place, downloads: downloads, files: files, media: media),
      ),
    );
    await tester.pump();
    expect(find.widgetWithText(PlaceLink, 'Season 1'), findsOneWidget, reason: 'opened by its address');
    Uri? link(String label) => tester.getSemantics(find.text(label).first).getSemanticsData().linkUrl;
    expect('${link('Settings')}', '/settings');
    await tester.tap(find.text('Settings').first);
    await tester.pump();
    expect((place.at.join('/'), '${link('Files')}'), ('settings', '/files/Series/Season%201'));
    await tester.tap(find.text('Maya'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Sign out'), findsOneWidget);
    expect(find.text('Add server…'), findsNothing);
    expect(find.text('Cabin'), findsNothing);
    handle.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('the browser history: every step once, Back never adds one and always gets out', (tester) async {
    // A browser as the app sees it: a list of addresses and where we are in it.
    final history = ['/'];
    var at = 0, again = 0;
    var left = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.navigation, (c) async {
      if (c.method != 'routeInformationUpdated') return null;
      final uri = Uri.decodeComponent(c.arguments['uri']);
      if (c.arguments['replace'] == true) {
        history[at] = uri;
      } else {
        history.replaceRange(++at, history.length, [uri]);
      }
      return null;
    });
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> browser(int by) async {
      if (at + by < 0) {
        left = true;
        return;
      }
      at += by;
      final m = const JSONMethodCodec().encodeMethodCall(
        MethodCall('pushRouteInformation', {'location': Uri.encodeFull(history[at]), 'state': null}),
      );
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage('flutter/navigation', m, (_) {});
      await settle();
      if (again > 0) {
        again--;
        await browser(-1);
      }
    }

    late Servers servers;
    await tester.runAsync(() async => (servers, _) = await used());
    window(tester, const Size(1280, 800));
    await tester.pumpWidget(App(servers: servers, back: () => again++));
    await settle();
    expect(history, ['/downloads'], reason: 'the first address is replaced, or Back could never leave');
    await tester.tap(find.text('Files'));
    await settle();
    await tester.tap(find.text('Private folder'));
    await settle();
    const all = ['/downloads', '/files', '/files/Private folder'];
    expect((history.join(' '), at), (all.join(' '), 2));
    await browser(-1);
    expect((history.join(' '), at), (all.join(' '), 1));
    expect(find.widgetWithText(PlaceLink, 'Private folder'), findsNothing);
    await browser(1);
    expect((history.join(' '), at), (all.join(' '), 2));
    expect(find.widgetWithText(PlaceLink, 'Private folder'), findsOneWidget);

    // Something is open above the page: Back closes it, the page stays.
    void open(String text) => showDialog(
      context: tester.element(find.byType(NavigationRail)),
      builder: (_) => Center(child: Text(text)),
    );
    open('first');
    await settle();
    open('second');
    await settle();
    await browser(-1);
    expect([find.text('first').evaluate().length, find.text('second').evaluate().length], [1, 0]);
    await browser(-1);
    expect(find.text('first'), findsNothing);
    expect(find.widgetWithText(PlaceLink, 'Private folder'), findsOneWidget);

    // Closed with a tap instead: Back must not need an extra press, and the next page takes the step over.
    open('third');
    await settle();
    await tester.tapAt(const Offset(600, 700));
    await settle();
    expect(find.text('third'), findsNothing);
    await browser(-1);
    expect(find.widgetWithText(PlaceLink, 'Private folder'), findsNothing);
    expect(history[at], '/files');
    open('fourth');
    await settle();
    await tester.tapAt(const Offset(600, 700));
    await settle();
    await tester.tap(find.text('Settings'));
    await settle();
    expect(history.sublist(0, at + 1), ['/downloads', '/files', '/settings']);

    // On the first page something open is closed before Back leaves the site.
    await browser(-1);
    await browser(-1);
    expect((history[at], left), ('/downloads', false));
    open('fifth');
    await settle();
    await browser(-1);
    expect((find.text('fifth').evaluate().length, left), (0, false));
    await browser(-1);
    expect(left, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
  });
}
