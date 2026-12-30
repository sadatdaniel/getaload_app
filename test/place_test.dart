import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/state/place.dart';

void main() {
  test('Back walks up, then to Downloads, then out', () {
    final p = Place()..go(['files', 'Backup', 'photos.zip', '!', '2026']);
    final way = <String>[];
    while (p.back()) {
      way.add(p.at.join('/'));
    }
    expect(way, ['files/Backup/photos.zip/!', 'files/Backup', 'files', 'downloads']);
  });

  test('a section is found as it was left; tapping it again goes to its start', () {
    final p = Place()..go(['files', 'Series', 'Season 1']);
    p.go(['settings', 'player']);
    expect(p.inside('files'), ['Series', 'Season 1']);
    expect(p.to('files'), ['files', 'Series', 'Season 1']);
    p.go(p.to('files'));
    expect(p.to('files'), ['files']);
    p.forget();
    expect(p.at, ['downloads']);
    expect([...p.inside('files'), ...p.inside('settings')], isEmpty);
  });

  test('addresses survive the names people give their folders', () {
    for (final at in [
      ['files', 'Séries & Films', '100% real?', 'a+b #1', 'x;y=z'],
      ['discover', 'series', 'tt0000001:1:2'],
    ]) {
      expect(Place.parse(Uri.parse(Place.address(at).toString())), at);
    }
    expect((Place()..go(Place.parse(Uri.parse('/nonsense/x')))).at, ['downloads']);
    expect((Place()..go(Place.parse(Uri.parse('/')))).at, ['downloads']);
  });
}
