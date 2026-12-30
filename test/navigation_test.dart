import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/api.dart';

void main() {
  test('names sort the way people count', () {
    final names = [
      'Episode 10.mkv',
      'episode 2.mkv',
      'Episode 1.mkv',
      'S02E01',
      'S01E10',
      'S01E9',
      'a',
      'A 1',
      '007',
      '7',
    ];
    expect(names..sort(byName), [
      '007',
      '7',
      'a',
      'A 1',
      'Episode 1.mkv',
      'episode 2.mkv',
      'Episode 10.mkv',
      'S01E9',
      'S01E10',
      'S02E01',
    ]);
    expect(byName('same', 'same'), 0);
    expect(byName('99999999999999999999998', '99999999999999999999999'), lessThan(0)); // longer than an int
  });
}
