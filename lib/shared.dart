// Links and .torrent files handed over by other apps (Android: Share, tapping a magnet link, opening a .torrent).
// They wait here until the Downloads page takes them; nothing is downloaded before the person says so.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'add.dart' show splitLinks;
import 'api.dart' show isDownloadLink;
import 'ui.dart' show isPhone;

typedef Shared = ({String links, (String, Uint8List)? torrent});

final shared = ValueNotifier<Shared?>(null);

const _channel = MethodChannel('getaload/system');

/// Call once at start.
Future<void> listenForShared() async {
  if (!isPhone) return;
  _channel.setMethodCallHandler((c) async {
    if (c.method == 'shared') shared.value = readShared(c.arguments) ?? shared.value;
  });
  try {
    shared.value = readShared(await _channel.invokeMethod('shared'));
  } on MissingPluginException {
    // not Android
  }
}

/// Shared text is often "Title https://…": only its links are kept.
Shared? readShared(Object? m) {
  if (m is! Map) return null;
  if (m['bytes'] case final Uint8List b) return (links: '', torrent: ('${m['name']}', b));
  final links = splitLinks('${m['text'] ?? ''}').where(isDownloadLink).join('\n');
  return links.isEmpty ? null : (links: links, torrent: null);
}
