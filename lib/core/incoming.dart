// What comes in from Android. Links and .torrent files handed over by other apps (Share, a magnet link, opening a
// .torrent) wait here until the Downloads page takes them; nothing is downloaded before the person says so. A tap on a
// notification waits here too.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'api.dart' show isDownloadLink, splitLinks;
import 'device.dart' show isPhone;

typedef Shared = ({String links, (String, Uint8List)? torrent});

final shared = ValueNotifier<Shared?>(null);

/// What a tapped notification is about: `download:id`, `phone:file name` or `downloads`.
final opened = ValueNotifier<String?>(null);

/// Android about the work in the background: "pause" (the person ends it), "wait" (the network is gone) or "go" (it runs
/// again).
void Function(String what)? onWork;

const _channel = MethodChannel('getaload/system');

/// Call once at start.
Future<void> listenForShared() async {
  if (!isPhone) return;
  void take(Object? m) {
    if (m is Map && m['open'] is String) opened.value = m['open'];
    shared.value = readShared(m) ?? shared.value;
  }

  _channel.setMethodCallHandler((c) async {
    if (c.method == 'shared') take(c.arguments);
    if (c.method == 'work') onWork?.call(c.arguments);
  });
  try {
    take(await _channel.invokeMethod('shared'));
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
