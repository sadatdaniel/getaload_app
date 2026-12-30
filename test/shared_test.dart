import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/incoming.dart';

void main() {
  test('what other apps share: only links and .torrent files', () {
    expect(readShared({'text': 'A film https://example.com/v?id=1'})!.links, 'https://example.com/v?id=1');
    expect(readShared({'text': 'magnet:?xt=urn:btih:abc'})!.links, 'magnet:?xt=urn:btih:abc');
    expect(readShared({'text': 'no link here'}), isNull);
    expect(readShared({'text': 'file:///etc/passwd javascript:alert(1)'}), isNull);
    expect(readShared(null), isNull);
    expect(readShared({'name': 'a.torrent', 'bytes': Uint8List(3)})!.torrent!.$1, 'a.torrent');
  });
}
