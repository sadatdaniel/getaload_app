// What kind of device this is, and what to call it in words its owner recognises.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

export 'net.dart' if (dart.library.js_interop) 'net_web.dart' show browserAgent, browserBack, browserSave, ownMenu;

/// Android or iOS: phone-only features (screen rotation, downloads to the phone) are hidden on the web and on desktops.
final isPhone =
    !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

/// A computer (also its browser), as opposed to a phone or tablet: mouse and keyboard first.
final isDesktop = const {
  TargetPlatform.windows,
  TargetPlatform.linux,
  TargetPlatform.macOS,
}.contains(defaultTargetPlatform);

/// "Firefox on Windows", from what the browser says about itself. Most name others too, so the order matters.
String browserName(String agent) {
  String first(Map<String, String> names, String other) =>
      names.entries.where((e) => agent.contains(e.key)).firstOrNull?.value ?? other;
  final browser = first({
    'Edg': 'Edge',
    'OPR/': 'Opera',
    'SamsungBrowser': 'Samsung Internet',
    'Firefox': 'Firefox',
    'FxiOS': 'Firefox',
    'CriOS': 'Chrome',
    'Chrome': 'Chrome',
    'Safari': 'Safari',
  }, 'Browser');
  final system = first({
    'Android': 'Android',
    'iPhone': 'iPhone',
    'iPad': 'iPad',
    'Windows': 'Windows',
    'Mac OS': 'Mac',
    'CrOS': 'Chromebook',
    'Linux': 'Linux',
  }, '');
  return system.isEmpty ? browser : '$browser on $system';
}

/// "Pixel 9", as Android knows it.
Future<String> phoneName() async {
  final p = defaultTargetPlatform.name;
  try {
    return (await const MethodChannel('getaload/system').invokeMethod<String>('model'))!;
  } catch (_) {
    return p[0].toUpperCase() + p.substring(1);
  }
}

/// The name without the id that only tells two of the same kind apart; unchanged when it has none.
String deviceTitle(String name) => name.replaceFirst(RegExp(r' [0-9a-f]{4}$'), '');

/// "today", "yesterday", "12 days ago", from a Unix time.
String daysAgo(int unix, DateTime now) {
  final t = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
  // Whole calendar days; UTC, because a day with a clock change isn't 24 hours long.
  final n = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
  return n <= 0 ? 'today' : (n == 1 ? 'yesterday' : '$n days ago');
}
