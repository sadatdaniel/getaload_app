// Media: what belongs together, in which order it plays, and where to go on.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/api.dart';
import 'package:getaload/core/settings.dart';
import 'package:getaload/shared/library.dart';
import 'package:getaload/shared/middle_text.dart';
import 'package:getaload/shared/theme.dart';
import 'package:getaload/state/downloads.dart';
import 'package:getaload/state/media.dart';
import 'package:getaload/state/place.dart';
import 'package:shared_preferences/shared_preferences.dart';

FileEntry file(String path, [int day = 1]) =>
    FileEntry(name: path.split('/').last, path: path, size: 1000, modTime: DateTime(2026, 12, day));

void main() {
  test('names of downloads become titles, names of people stay', () {
    expect(
      [
        for (final n in [
          'Mountain.Light.2023.1080p.WEB.x265-GRP',
          'The_Long_Way_Home_720p',
          'River.Stories.WEB-DL.x264',
          'Mountain Light (2023)',
          'Evening Tapes',
          'v1.2',
        ])
          titleOf(n),
      ],
      ['Mountain Light (2023)', 'The Long Way Home', 'River Stories', 'Mountain Light (2023)', 'Evening Tapes', 'v1.2'],
    );
    expect(
      [
        for (final n in ['River.Stories.S01E03.1080p.mkv', 's1e10.mkv', 'Show S02E01-E02.mkv', 'Boss05.mkv', 'x.mkv'])
          episodeOf(n),
      ],
      ['Episode 3', 'Episode 10', 'Episodes 1 and 2', null, null],
    );
  });

  test('seasons and discs are recognised, other names are not', () {
    expect(
      [
        for (final n in [
          'Season 1',
          'River.Stories.S02.1080p.WEB',
          'River Stories - Season 10',
          'River.Stories.S01E05.720p',
          'Disc 2',
          'CD1',
          'Staffel 3',
          'Boss 05',
          'Series',
          'Dune Part 2',
          'Class of 2019',
        ])
          partOf(n),
      ],
      [
        ('', 'Season 1', 1),
        ('River.Stories', 'Season 2', 2),
        ('River Stories', 'Season 10', 10),
        ('River.Stories', 'Season 1', 1),
        ('', 'Disc 2', 2),
        ('', 'Disc 1', 1),
        ('', 'Season 3', 3),
        null,
        null,
        null,
        null,
      ],
    );
  });

  test('one entry per folder; the seasons of a series share one and play in order', () {
    final fs = MediaFolder.group([
      file('/Series/River Stories/Season 2/River.Stories.S02E01.mkv', 9),
      file('/Series/River Stories/Season 1/River.Stories.S01E10.mkv'),
      file('/Series/River Stories/Season 1/River.Stories.S01E2.mkv'),
      file('/Series/River Stories/Making of.mkv'),
      file('/Movies/Paper Boats (2021)/Paper Boats.mkv', 5),
      file('/Movies/Mountain Light (2023)/Mountain Light.mkv', 6),
      file('/Music/Evening Tapes/02.mp3', 2),
      file('/Music/Evening Tapes/01.mp3', 2),
      file('/podcast.m4a', 7),
      // As torrents bring them: seasons and single episodes side by side.
      file('/Harbour.Tales.S01.1080p.WEB/Harbour.Tales.S01E01.mkv', 3),
      file('/Harbour.Tales.S01E02.1080p.WEB/Harbour.Tales.S01E02.mkv', 3),
      file('/harbour.tales.S02.720p/Harbour.Tales.S02E01.mkv', 3),
      file('/Season 1/x.mkv'), // no name to be found: a folder like any other
    ]);
    expect(
      [for (final f in fs) '${f.id} | ${f.title} | ${f.contents}'],
      [
        'Series/River Stories | River Stories | 2 seasons, 4 videos',
        '~ | Not in a folder | 1 song',
        'Movies/Mountain Light (2023) | Mountain Light (2023) | 1 video',
        'Movies/Paper Boats (2021) | Paper Boats (2021) | 1 video',
        'Harbour Tales | Harbour Tales | 2 seasons, 3 videos',
        'Music/Evening Tapes | Evening Tapes | 2 songs',
        'Season 1 | Season 1 | 1 video',
      ],
    );
    expect(
      [for (final e in fs.first.files) e.name],
      ['River.Stories.S01E2.mkv', 'River.Stories.S01E10.mkv', 'River.Stories.S02E01.mkv', 'Making of.mkv'],
    );
    expect([for (final p in fs.first.parts) p.label], ['Season 1', 'Season 2', '']);
  });

  test('it goes on with what was stopped, then with what comes after, also across seasons and devices', () async {
    SharedPreferences.setMockInitialValues({});
    final s = AppSettings.instance;
    await s.load();
    const srv = 'http://127.0.0.1:1';
    const paths = ['/Show/Season 1/a.mkv', '/Show/Season 1/b.mkv', '/Show/Season 2/c.mkv'];
    await s.saveList('$srv|Maya|media', [
      for (final p in [...paths, '/Songs/1.mp3', '/Songs/2.mp3']) file(p).toJson(),
    ]);
    final downloads = Downloads(const Server(url: srv, token: 't', name: 'x', user: 'Maya'));
    final m = Media(downloads, Place())..start();
    final show = m.all!.firstWhere((f) => f.title == 'Show'), songs = m.all!.firstWhere((f) => f.music);
    expect((m.next(show), m.progress(show), m.going.length), (null, 0, 0));

    const hour = Duration(hours: 1);
    Future<void> watch(String path, Duration pos) async {
      final id = 'server:$srv::$path';
      await s.savePosition(id, pos, hour);
      await s.touchRecent(
        {
          'id': id,
          'title': path,
          'source': {'server': srv, 'path': path, 'archive': ''},
        },
        pos,
        hour,
      );
      await Future.delayed(const Duration(milliseconds: 2)); // the next one is later
    }

    await watch(paths[1], const Duration(minutes: 30));
    expect((m.next(show), m.seen(show.files[1])!.done), (1, false));
    expect(m.progress(show), closeTo(0.5 / 3, 0.001));
    await watch(paths[1], const Duration(minutes: 59));
    expect((m.next(show), m.seen(show.files[1])!.done), (2, true), reason: 'the next season follows');
    expect(m.going.single, (show, 2));
    await watch('/Songs/1.mp3', const Duration(minutes: 59));
    expect(m.next(songs), isNull, reason: 'a finished song starts nothing');

    // Watched to the end on the phone: this device learns it, and an older app never sees that key.
    final later = DateTime.now().millisecondsSinceEpoch + 5000;
    await s.mergeWatched(
      srv,
      const [],
      finished: [
        {'path': paths[2], 'archive': '', 'at': later},
      ],
    );
    expect((m.next(show), m.watched(show)), (null, false));
    await watch(paths[0], const Duration(minutes: 59));
    expect(m.watched(show), isTrue);
    await s.forgetServer(srv);
    expect(m.watched(show), isFalse, reason: 'it leaves with the person');
    m.dispose();
    downloads.dispose();
  });

  test('an address finds its folder whatever its case; Back leads to the start', () {
    final p = Place()..go(['media', 'Series', 'River Stories']);
    expect(p.back(), isTrue);
    expect(p.at, ['media']);
  });

  testWidgets('the page: cards, search, a folder with its seasons; nothing is cut off at any size', (t) async {
    SharedPreferences.setMockInitialValues({});
    final s = AppSettings.instance;
    const srv = 'http://127.0.0.1:1';
    late Downloads downloads;
    late Media m;
    final place = Place()..go(['media']);
    await t.runAsync(() async {
      await s.load();
      await s.saveList('$srv|Maya|media', [
        for (var i = 1; i < 12; i++)
          file('/Series/River Stories/Season ${i ~/ 6 + 1}/River.Stories.S01E$i.mkv').toJson(),
        file('/Movies/An Unusually Long Title About Many Things (2024)/film.mkv').toJson(),
        file('/Music/Evening Tapes/01 - A song with a very long name that never ends.mp3').toJson(),
      ]);
      for (final (path, at) in [('Season 1/River.Stories.S01E1', 59), ('Season 1/River.Stories.S01E2', 20)]) {
        final id = 'server:$srv::/Series/River Stories/$path.mkv';
        await s.savePosition(id, Duration(minutes: at), const Duration(hours: 1));
        await s.touchRecent(
          {
            'id': id,
            'title': '',
            'source': {'server': srv, 'path': '/Series/River Stories/$path.mkv', 'archive': ''},
          },
          Duration(minutes: at),
          const Duration(hours: 1),
        );
      }
      downloads = Downloads(const Server(url: srv, token: 't', name: 'x', user: 'Maya'));
      m = Media(downloads, place)..start();
    });
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Finder named(String name) => find.byWidgetPredicate((w) => w is MiddleText && w.text == name);
    for (final (size, text, bare) in const [
      (Size(320, 568), 1.0, true),
      (Size(360, 640), 2.0, true),
      (Size(390, 800), 1.0, false),
      (Size(640, 360), 1.5, false),
      (Size(1366, 768), 1.0, false),
      (Size(2560, 1440), 1.0, false),
    ]) {
      t.view.physicalSize = size;
      await t.pumpWidget(
        MaterialApp(
          theme: appTheme(Brightness.light),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(
            body: MediaPage(media: m, place: place, bare: bare),
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull, reason: 'start $size $text');
      expect(
        find.byWidgetPredicate((w) => w is MiddleText && w.text.startsWith('Season 1, Episode 2')),
        findsOneWidget,
        reason: 'where to go on',
      );
      m.query = 'tapes';
      await t.pump();
      expect([for (final f in m.shown!) f.title], ['Evening Tapes']);
      m.query = null;
      place.go(['media', 'series', 'river stories']);
      await t.pump();
      expect(t.takeException(), isNull, reason: 'folder $size $text');
      expect([named('Episode 1').evaluate().length, find.text('Season 1').evaluate().length], [1, 1]);
      expect(find.text('Continue'), findsOneWidget);
      place.go(['media']);
      await t.pump();
    }
    place.go(['media', 'gone']);
    await t.pump();
    expect(find.text('There is nothing to play here any more.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    m.dispose();
    downloads.dispose();
  });
}
