// The Downloads page against a small server on this computer.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/format.dart';
import 'package:getaload/core/api.dart';
import 'package:getaload/shared/jobs.dart';
import 'package:getaload/core/settings.dart';
import 'package:getaload/state/place.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> job(String id, String state, {String error = ''}) => {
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
};

void main() {
  late HttpServer server;
  late List<String> asked; // what the page asked for, apart from reading
  final jobs = [job('broken', 'failed', error: 'server answered 503'), job('next', 'queued'), job('film', 'metadata')];

  Future<void> start() async {
    asked = [];
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((r) async {
      final body = await utf8.decoder.bind(r).join();
      Object? out;
      if (r.method == 'GET' && r.uri.path == '/v1/jobs') out = jobs;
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

  Future<void> show(WidgetTester t) async {
    HttpOverrides.global = null; // real requests, to this computer only
    SharedPreferences.setMockInitialValues({});
    await t.runAsync(() async {
      await AppSettings.instance.load();
      await start();
    });
    await t.binding.setSurfaceSize(const Size(800, 1000));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JobsView(
            server: Server(url: 'http://127.0.0.1:${server.port}', token: 't', name: 'Home', user: 'Maya'),
            place: Place(),
          ),
        ),
      ),
    );
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() => server.close(force: true));
    await t.binding.setSurfaceSize(null);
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
    expect(find.text('Waiting for a free slot'), findsOneWidget);
    expect(find.text('Getting details'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget); // only the one that is working

    await t.tap(find.byTooltip('Actions').first);
    await settle(t, seconds: 1);
    expect(find.text('Retry'), findsNWidgets(2)); // on the row and in its menu
    expect(find.text('Pause'), findsNothing);
    expect(find.textContaining('Standard'), findsNothing);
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
