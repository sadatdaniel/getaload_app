// The Downloads page against a small server on this computer.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/format.dart';
import 'package:getaload/core/api.dart';
import 'package:getaload/core/settings.dart';
import 'package:getaload/shared/download_details.dart';
import 'package:getaload/shared/download_row.dart';
import 'package:getaload/state/downloads.dart';
import 'package:getaload/web/downloads.dart';
import 'package:getaload/state/place.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> job(String id, String state, {String error = '', Map<String, dynamic> more = const {}}) => {
  'id': id,
  'kind': 'web',
  'source': 'http://files.test/$id.zip',
  'name': '$id.zip',
  'mode': 'standard',
  'want': 'running',
  'state': state,
  'error': error,
  'done': 0,
  'total': -1,
  ...more,
};

void main() {
  late HttpServer server;
  late List<String> asked; // what the page asked for, apart from reading
  late Downloads downloads;
  late Place place;
  late List<Map<String, dynamic>> jobs;
  final running = [
    {'id': 'film', 'done': 0, 'total': -1, 'rate': 0},
  ];
  final files = [
    {'path': 'Trip/film 10.mkv', 'length': 1000, 'completed': 0, 'priority': 'normal'},
    {'path': 'Trip/film 2.mkv', 'length': 3000, 'completed': 1500, 'priority': 'normal'},
    {'path': 'Trip/notes.txt', 'length': 10, 'completed': 0, 'priority': 'skip'},
  ];
  setUp(
    () =>
        jobs = [job('broken', 'failed', error: 'server answered 503'), job('next', 'queued'), job('film', 'metadata')],
  );

  Future<void> start() async {
    asked = [];
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((r) async {
      final body = await utf8.decoder.bind(r).join();
      Object? out;
      if (r.uri.path == '/v1/events') {
        r.response.headers.contentType = ContentType('text', 'event-stream');
        r.response.bufferOutput = false;
        r.response.write('data: ${jsonEncode(running)}\n\n');
        await r.response.flush();
        return; // stays open
      }
      if (r.method == 'GET' && r.uri.path == '/v1/jobs') out = jobs;
      if (r.method == 'GET' && r.uri.path.endsWith('/files')) out = files;
      if (r.method == 'PUT' || r.method == 'DELETE') {
        asked.add('${r.method} ${r.uri} $body'.trim());
        out = {};
        if (r.method == 'DELETE') jobs.removeWhere((j) => r.uri.path.endsWith('/${j['id']}'));
        if (r.uri.path.contains('/files/')) {
          files[int.parse(r.uri.pathSegments[4])]['priority'] = jsonDecode(body)['priority'];
        }
      }
      if (r.method == 'POST' && r.uri.path == '/v1/probe') out = {'kind': 'web'};
      if (r.method == 'POST' && r.uri.path.startsWith('/v1/jobs')) {
        final source = body.isEmpty ? '' : jsonDecode(body)['source'];
        asked.add('${r.uri.path} $source'.trim());
        if ('$source'.contains('bad')) {
          r.response.statusCode = 400;
          out = {'detail': 'unsupported source'};
        } else {
          out = {'id': '$source'.startsWith('magnet:') ? 'film' : 'new'};
        }
      }
      if (out == null) r.response.statusCode = 404;
      r.response.write(jsonEncode(out ?? {}));
      await r.response.close();
    });
  }

  // Answers arrive in real time, timers of the page run in the test's time: a little of both.
  Future<void> settle(WidgetTester t, {int seconds = 0}) async {
    await t.pump(Duration(seconds: seconds));
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> show(WidgetTester t, {Size size = const Size(800, 1000)}) async {
    HttpOverrides.global = null; // real requests, to this computer only
    SharedPreferences.setMockInitialValues({});
    await t.runAsync(() async {
      await AppSettings.instance.load();
      await start();
    });
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    place = Place();
    downloads = Downloads(Server(url: 'http://127.0.0.1:${server.port}', token: 't', name: 'Home', user: 'Maya'))
      ..start();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WebDownloads(downloads: downloads, place: place),
        ),
      ),
    );
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    downloads.dispose();
    await t.runAsync(() => server.close(force: true));
    t.view.reset();
    await t.pump(const Duration(seconds: 40)); // what the closed page had started runs out
  }

  String field(WidgetTester t) => t.widget<TextField>(find.byType(TextField)).controller!.text;
  Future<void> add(WidgetTester t, String links) async {
    await t.enterText(find.byType(TextField), links);
    await t.tap(find.text('Download'));
    await settle(t);
  }

  testWidgets('a failed download offers Retry, a waiting one says so and shows no moving bar', (t) async {
    await show(t);
    for (var i = 0; i < 10 && !downloads.find('film')!.running; i++) {
      await settle(t); // the first progress
    }
    expect(find.text('Waiting for a free slot'), findsOneWidget);
    expect(find.text('Getting details'), findsOneWidget);

    expect(find.byType(LinearProgressIndicator), findsOneWidget); // only the one that is working

    await t.tap(find.byTooltip('Actions').first);
    await settle(t, seconds: 1);
    expect(find.text('Retry'), findsNWidgets(2)); // on the row and in its menu
    expect(find.text('Pause'), findsNWidgets(2)); // on the rows of the other two, not in its menu
    await t.tap(find.text('Retry').last);
    await settle(t, seconds: 1);
    expect(asked, ['/v1/jobs/broken/resume']);
    await close(t);
  });

  testWidgets('a link that could not be added stays, with the reason; one that worked goes', (t) async {
    await show(t);
    await add(t, 'http://files.test/good.zip http://files.test/bad.zip');
    expect(field(t), 'http://files.test/bad.zip');
    expect(
      find.text("1 of 2 not added: This can't be downloaded. Use a web link, a magnet link or a .torrent file."),
      findsOneWidget,
    );
    await add(t, 'http://files.test/good.zip');
    expect(field(t), '');
    expect(find.textContaining('not added'), findsNothing);

    // Pasting the next link while one is being added must not lose it, and a second Enter must not add twice.
    asked.clear();
    await t.enterText(find.byType(TextField), 'http://files.test/one.zip');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.enterText(find.byType(TextField), 'http://files.test/one.zip http://files.test/two.zip');
    await settle(t);
    expect(asked, ['/v1/jobs http://files.test/one.zip']);
    expect(field(t), 'http://files.test/two.zip');
    await close(t);
  });

  testWidgets('a link that is already there is asked about, not downloaded twice', (t) async {
    await show(t);
    await add(t, 'http://files.test/next.zip');
    expect(asked, isEmpty);
    expect(field(t), 'http://files.test/next.zip'); // once
    expect(find.text('Already in your downloads.'), findsOneWidget);
    await t.tap(find.text('Download again'));
    await settle(t);
    expect(asked, ['/v1/jobs http://files.test/next.zip']);
    expect(field(t), '');

    // Pasted anywhere on the page: Enter adds it.
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (c) async => c.method == 'Clipboard.getData' ? {'text': 'Look: http://files.test/pasted.zip'} : null,
    );
    // On a computer the page takes the keyboard by itself.
    FocusManager.instance.rootScope.descendants.firstWhere((n) => n.debugLabel == 'downloads').requestFocus();
    await t.pump();
    asked.clear();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(t);
    expect(field(t), 'http://files.test/pasted.zip');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(asked, ['/v1/jobs http://files.test/pasted.zip']);

    // A known torrent: the server answers with the download it has, whatever the link looks like.
    await add(t, 'magnet:?xt=urn:btih:0000000000000000000000000000000000000000');
    expect(find.text('Already in your downloads.'), findsOneWidget);
    expect(find.text('Download again'), findsNothing);
    await close(t);
  });

  testWidgets('a lost connection is said, and unsaid when the server is back', (t) async {
    await show(t);
    const lost = "Can't reach your server";
    final port = server.port;
    await t.runAsync(() => server.close(force: true));
    await settle(t, seconds: 3);
    await settle(t, seconds: 3);
    await settle(t, seconds: 5);
    expect(find.textContaining(lost), findsOneWidget);
    expect(find.text('broken.zip'), findsOneWidget); // the list stays

    await t.runAsync(() async {
      server = await HttpServer.bind('127.0.0.1', port);
      server.listen((r) {
        r.response.write(r.uri.path == '/v1/jobs' ? jsonEncode(jobs) : '{}');
        r.response.close();
      });
    });
    await settle(t, seconds: 10);
    await settle(t, seconds: 3);
    expect(find.textContaining(lost), findsNothing);
    await close(t);
  });

  testWidgets('filters show their part, and finished ones can be cleared, with Undo', (t) async {
    jobs.addAll([
      job('done1', 'done', more: {'path': 'a.zip', 'total': 5}),
      job('done2', 'done', more: {'path': 'b.zip', 'total': 5}),
      job('shares', 'seeding', more: {'kind': 'torrent', 'path': 'c', 'total': 5}),
    ]);
    await show(t);
    expect(find.byType(DownloadRow), findsNWidgets(6));
    await t.tap(find.text('Needs attention 1'));
    await settle(t);
    expect(find.byType(DownloadRow), findsOneWidget);
    expect(find.text('broken.zip'), findsOneWidget);
    await t.tap(find.text('All'));
    await settle(t);

    await t.tap(find.text('Clear finished'));
    await settle(t, seconds: 1);
    expect(find.byType(DownloadRow), findsNWidgets(4));
    expect(find.text('2 finished downloads cleared. Their files stay.'), findsOneWidget);
    await t.tap(find.text('Undo'));
    await settle(t, seconds: 8);
    expect(find.byType(DownloadRow), findsNWidgets(6));
    expect(asked, isEmpty);

    await t.tap(find.text('Clear finished'));
    await settle(t, seconds: 8);
    await settle(t);
    expect(asked, ['DELETE /v1/jobs/done1?deleteFiles=false', 'DELETE /v1/jobs/done2?deleteFiles=false']);
    expect(find.text('shares.zip'), findsOneWidget, reason: 'still shared with others');
    await close(t);
  });

  testWidgets('a running download is a button for the browser and screen readers, not a progress bar', (t) async {
    jobs.add(job('trip', 'downloading', more: {'done': 1500, 'total': 4000}));
    final handle = t.ensureSemantics();
    await show(t);
    final row = t.getSemantics(find.text('trip.zip')).getSemanticsData();
    expect(row.role, isNot(SemanticsRole.progressBar));
    expect((row.flagsCollection.isButton, row.hasAction(SemanticsAction.tap)), (true, true));
    expect(row.label, contains('37%'));
    handle.dispose();
    await close(t);
  });

  testWidgets('nothing is cut off in small windows, with large text, or in the details', (t) async {
    const long = 'A rather long name of a lecture recording that nobody would type (part 3 of 12) [1080p].mp4';
    jobs.addAll([
      job('trip', 'downloading', more: {'kind': 'torrent', 'name': long, 'done': 1500, 'total': 4000}),
      job('done', 'done', more: {'name': long, 'path': 'a/$long', 'total': 5}),
      job(
        'site',
        'failed',
        error: 'ERROR: [demo] Sign in to confirm you’re not a bot. Use --cookies',
        more: {'name': long},
      ),
    ]);
    await show(t);
    for (final (size, text) in const [
      (Size(320, 568), 1.0),
      (Size(360, 640), 2.0),
      (Size(568, 320), 1.5),
      (Size(840, 700), 2.0),
      (Size(1200, 700), 2.0),
    ]) {
      t.view.physicalSize = size;
      t.platformDispatcher.textScaleFactorTestValue = text;
      for (final id in ['trip', 'site', 'done']) {
        place.go(['downloads', id]);
        await settle(t);
        if (size.width < 840) {
          final page = MaterialPageRoute(
            builder: (_) => DownloadPage(downloads: downloads, place: place, id: id),
          );
          Navigator.of(t.element(find.byType(WebDownloads))).push(page);
          await settle(t, seconds: 1);
          expect(find.byType(DownloadDetails), findsOneWidget);
          Navigator.of(t.element(find.byType(DownloadDetails))).pop();
          await settle(t, seconds: 1);
        } else {
          expect(find.byType(DownloadDetails), findsOneWidget);
        }
      }
    }
    t.platformDispatcher.clearTextScaleFactorTestValue();
    await close(t);
  });

  testWidgets('wide windows show the details beside the list; files of a torrent can be left out', (t) async {
    jobs.add(job('trip', 'downloading', more: {'kind': 'torrent', 'done': 1500, 'total': 4000}));
    await show(t, size: const Size(1366, 900));
    expect(find.text('Needs attention'), findsOneWidget, reason: 'filters in a column');
    await t.tap(find.text('trip.zip'));
    await settle(t, seconds: 1);
    expect(place.at, ['downloads', 'trip']);
    expect(find.byType(DownloadDetails), findsOneWidget);
    expect(find.text('2 of 3 files'), findsOneWidget);
    double y(String name) => t.getTopLeft(find.text(name)).dy;
    expect(y('film 2.mkv'), lessThan(y('film 10.mkv')));

    await t.tap(find.text('film 10.mkv')); // the first one in the server's list, the second one here
    await settle(t);
    expect(asked, ['PUT /v1/jobs/trip/files/0/priority {"priority":"skip"}']);
    expect(find.text('1 of 3 files'), findsOneWidget);
    await t.tap(find.text('film 2.mkv')); // the last one can't be left out as well
    await settle(t);
    expect(asked, hasLength(1));
    // A server that doesn't say priorities would never finish it: nothing to choose there.
    for (final f in files) {
      f.remove('priority');
    }
    place.go(['downloads']);
    await settle(t);
    place.go(['downloads', 'trip']);
    await settle(t);
    await t.tap(find.text('film 10.mkv'));
    await settle(t);
    expect(asked, hasLength(1));
    await t.tap(find.byTooltip('Close'));
    await settle(t);
    expect((place.at.join('/'), find.byType(DownloadDetails).evaluate().length), ('downloads', 0));
    await close(t);
  });

  testWidgets('what becomes ready is told once; what was ready before the app looked is not', (t) async {
    jobs = [job('old', 'done'), job('film', 'downloading'), job('trip', 'downloading')];
    await show(t);
    final ready = <String>[];
    downloads.onReady = (d) => ready.add(d.id);
    downloads.load();
    await settle(t);
    expect(ready, isEmpty);
    jobs = [job('old', 'done'), job('film', 'done'), job('trip', 'seeding'), job('new', 'done')];
    downloads.load();
    await settle(t);
    jobs = [job('old', 'done'), job('film', 'done'), job('trip', 'done'), job('new', 'done')];
    downloads.load();
    await settle(t);
    expect(ready, ['film', 'trip'], reason: 'a torrent is ready when it starts sharing, not again when that ends');
    await close(t);
  });

  test('a download says in words how it is doing', () {
    final now = DateTime(2026, 12, 31, 14, 30);
    int ago(int s) => now.subtract(Duration(seconds: s)).millisecondsSinceEpoch ~/ 1000;
    Download d(String state, [Map<String, dynamic> more = const {}, Map<String, dynamic>? live]) =>
        Download(job('x', state, more: more), live, (live?['rate'] ?? 0).toDouble());
    expect(
      d('downloading', {}, {'done': 1 << 20, 'total': 4 << 20, 'rate': 1 << 10}).status,
      '25% · 1.0 MB of 4.2 MB · 1.0 KB/s · about 51 min left',
    );
    expect(d('queued').status, 'Waiting for a free slot');
    expect(d('downloading', {'want': 'paused', 'done': 1, 'total': 4}).status, '25% · 1 B of 4 B');
    expect(d('paused', {'want': 'paused', 'done': 1, 'total': 4}).status, 'Paused · 25% · 1 B of 4 B');
    final failed = {'error': 'server answered 503'};
    expect(d('failed', failed).retries(now), isNull);
    expect(d('failed', {...failed, 'retryAt': ago(-120)}).retries(now), 'Trying again in 2 min.');
    expect(d('failed', {...failed, 'retryAt': ago(-30)}).retries(now), 'Trying again in less than a minute.');
    expect(d('failed', {...failed, 'retryAt': ago(30)}).retries(now), 'Trying again now.');
    expect(d('failed', {...failed, 'retryAt': ago(-86400)}).retries(now), 'Trying again in 10 min.');
    expect(
      [
        for (final s in ['done', 'seeding', 'failed', 'queued', 'paused', 'downloading'])
          d(s, {'want': s == 'paused' ? s : ''}).group,
      ],
      [Filter.finished, Filter.finished, Filter.attention, Filter.waiting, Filter.waiting, Filter.active],
    );
    expect(when(DateTime(2026, 12, 31, 9, 5), now), 'today 9:05');
    expect(when(DateTime(2026, 12, 30, 23, 59), now), 'yesterday 23:59');
    expect((when(DateTime(2026, 11, 2), now), when(DateTime(2025, 1, 3), now)), ('2 Nov', '3 Jan 2025'));
  });

  test('the time left reads like a person would say it', () {
    expect(timeLeft(0, 100), isNull);
    expect(timeLeft(-5, 100), isNull);
    expect(timeLeft(1000, 0), isNull);
    expect(timeLeft(20 * 100, 100), 'less than a minute left');
    expect(timeLeft(300 * 100, 100), 'about 5 min left');
    expect(timeLeft(2 * 3600 * 100, 100), 'about 2 h left');
    expect(timeLeft(5400 * 100, 100), 'about 1 h 30 min left');
    expect(timeLeft(3 * 86400 * 100, 100), 'more than a day left');
  });
}
