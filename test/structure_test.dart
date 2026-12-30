// How the code stays apart (docs/ux-audit-2026-12.md in the server repo, section I): core knows no screens, shared
// knows neither product, and web and android don't know each other.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no folder reaches into one it must not know', () {
    const forbidden = {
      'core': ['state/', 'shared/', 'web/', 'android/', 'flutter/material'],
      'state': ['shared/', 'web/', 'android/', 'flutter/material'],
      'shared': ['web/', 'android/'],
      'web': ['android/'],
      'android': ['web/'],
    };
    final wrong = [
      for (final MapEntry(key: dir, value: words) in forbidden.entries)
        if (Directory('lib/$dir').existsSync())
          for (final f in Directory('lib/$dir').listSync(recursive: true).whereType<File>())
            for (final line in f.readAsLinesSync().where((l) => l.startsWith(RegExp('import|export|    if '))))
              if (words.any((w) => line.contains("'../$w") || line.contains('package:$w'))) '${f.path}: $line',
    ];
    expect(wrong, isEmpty);
  });
}
