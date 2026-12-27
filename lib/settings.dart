// App settings (on this device) and remembered playback positions.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppSettings extends ChangeNotifier {
  static final instance = AppSettings();
  late SharedPreferences _p;

  Future<void> load() async => _p = await SharedPreferences.getInstance();

  int _int(String k, int d) => _p.getInt(k) ?? d;
  Future<void> _set(String k, Object v) async {
    if (v is int) await _p.setInt(k, v);
    if (v is double) await _p.setDouble(k, v);
    if (v is String) await _p.setString(k, v);
    if (v is bool) await _p.setBool(k, v);
    notifyListeners();
  }

  // ---- player ----

  /// Memory mpv may use to buffer ahead (MiB).
  int get bufferMiB => _int('bufferMiB', 64);
  set bufferMiB(int v) => _set('bufferMiB', v);

  /// How far ahead mpv reads (seconds).
  int get readaheadSecs => _int('readaheadSecs', 60);
  set readaheadSecs(int v) => _set('readaheadSecs', v);

  /// Seek buttons and double tap jump this many seconds.
  int get seekStep => _int('seekStep', 10);
  set seekStep(int v) => _set('seekStep', v);

  /// mpv hwdec: auto-safe (hardware when it is known to work), auto-copy, mediacodec, no (software).
  String get hwdec => _p.getString('hwdec') ?? 'auto-safe';
  set hwdec(String v) => _set('hwdec', v);

  double get subtitleScale => _p.getDouble('subtitleScale') ?? 1.0;
  set subtitleScale(double v) => _set('subtitleScale', v);

  /// Language codes tried first for audio and subtitles, e.g. "en,de".
  String get preferredLanguages => _p.getString('preferredLanguages') ?? '';
  set preferredLanguages(String v) => _set('preferredLanguages', v);

  /// The language last chosen in Find subtitles ("en"); its files are also switched on first when playing.
  /// Until then the device's language.
  String get subtitleLanguage => _p.getString('subtitleLanguage') ?? PlatformDispatcher.instance.locale.languageCode;
  set subtitleLanguage(String v) => _set('subtitleLanguage', v);

  // ---- look ----

  /// light (default), dark or system.
  String get theme => _p.getString('theme') ?? 'light';
  set theme(String v) => _set('theme', v);

  /// When a video ends, play the next media file of the same folder.
  bool get autoplayNext => _p.getBool('autoplayNext') ?? true;
  set autoplayNext(bool v) => _set('autoplayNext', v);

  bool get filesGrid => _p.getBool('filesGrid') ?? true;
  set filesGrid(bool v) => _set('filesGrid', v);

  // ---- app updates (Android) ----

  DateTime get appUpdateChecked => DateTime.fromMillisecondsSinceEpoch(_int('appUpdateChecked', 0));
  set appUpdateChecked(DateTime v) => _set('appUpdateChecked', v.millisecondsSinceEpoch);

  /// The version the person answered "Later" to.
  String get appUpdateSkipped => _p.getString('appUpdateSkipped') ?? '';
  set appUpdateSkipped(String v) => _set('appUpdateSkipped', v);

  // ---- adding torrents ----

  /// Show the options dialog when torrents are added; off after "Don't ask again".
  bool get torrentAsk => _p.getBool('torrentAsk') ?? true;
  set torrentAsk(bool v) => _set('torrentAsk', v);

  Map<String, dynamic> get torrentDefaults => jsonDecode(_p.getString('torrentDefaults') ?? '{}');
  set torrentDefaults(Map<String, dynamic> v) => _set('torrentDefaults', jsonEncode(v));

  // ---- adding video pages ----

  /// Show the video options dialog (video or audio, quality, container, subtitles) for a video link.
  bool get videoAsk => _p.getBool('videoAsk') ?? true;
  set videoAsk(bool v) => _set('videoAsk', v);

  /// The last choices: {audio: bool, quality, container, audioFormat, subs: [..]}.
  Map<String, dynamic> get videoDefaults => jsonDecode(_p.getString('videoDefaults') ?? '{}');
  set videoDefaults(Map<String, dynamic> v) => _set('videoDefaults', jsonEncode(v));

  // ---- resume ----

  Duration? position(String id) {
    final ms = _p.getInt('pos:$id');
    return ms == null ? null : Duration(milliseconds: ms);
  }

  /// Remembers where playback stopped; near the end it forgets, so the next play starts over.
  Future<void> savePosition(String id, Duration pos, Duration total) async {
    if (total > Duration.zero && pos > total * 0.95 || pos < const Duration(seconds: 5)) {
      await _p.remove('pos:$id');
    } else {
      await _p.setInt('pos:$id', pos.inMilliseconds);
    }
  }

  /// Recently played items, newest first: {item: Playable JSON, pos: ms, dur: ms}. Feeds "Continue watching".
  List<Map<String, dynamic>> get recent {
    final s = _p.getString('recent');
    return s == null ? [] : (jsonDecode(s) as List).cast<Map<String, dynamic>>();
  }

  /// Moves [item] to the front with its position; finished items drop out of the list.
  Future<void> touchRecent(Map<String, dynamic> item, Duration pos, Duration dur) async {
    // One entry per file: also drop one with another id for the same server file.
    String where(Map m) {
      final s = (m['source'] as Map?) ?? const {};
      return s['path'] == null ? '' : '${s['server']}:${s['archive'] ?? ''}:${s['path']}';
    }

    final here = where(item);
    final l = recent
        .where((r) => r['item']['id'] != item['id'] && (here.isEmpty || where(r['item'] as Map) != here))
        .toList();
    final finished = dur > Duration.zero && pos > dur * 0.95;
    final at = DateTime.now().millisecondsSinceEpoch;
    if (!finished) l.insert(0, {'item': item, 'pos': pos.inMilliseconds, 'dur': dur.inMilliseconds, 'at': at});
    await _set('recent', jsonEncode(l.take(30).toList()));
  }

  /// Takes what the signed-in user watched on other devices (from the server) where it is newer than here.
  /// Each entry: {title, path, archive, pos, dur, at}.
  Future<void> mergeWatched(String server, Iterable<Map<String, dynamic>> remote) async {
    final l = recent;
    for (final e in remote) {
      final id = 'server:$server:${e['archive'] ?? ''}:${e['path']}';
      final i = l.indexWhere((r) => r['item']['id'] == id);
      if (i >= 0 && ((l[i]['at'] ?? 0) as num) >= ((e['at'] ?? 0) as num)) continue;
      if (i >= 0) l.removeAt(i);
      await _p.setInt('pos:$id', (e['pos'] as num? ?? 0).toInt());
      l.add({
        'item': {
          'id': id,
          'title': e['title'] ?? '',
          'url': '', // rebuilt from source when played (signed links expire)
          'via': server,
          'source': {'server': server, 'path': e['path'], 'archive': e['archive'] ?? ''},
        },
        'pos': e['pos'] ?? 0,
        'dur': e['dur'] ?? 0,
        'at': e['at'] ?? 0,
      });
    }
    l.sort((a, b) => ((b['at'] ?? 0) as num).compareTo((a['at'] ?? 0) as num));
    await _set('recent', jsonEncode(l.take(30).toList()));
  }

  // ---- last-known lists: shown at once on the next start, then refreshed from the server ----

  static const _maxLists = 40; // browser storage is small (about 5 MB): only the most recent lists are kept

  /// A list saved by [saveList], or null. Keys start with `server|user|` so nobody sees another user's lists.
  List<dynamic>? savedList(String key) {
    final s = _p.getString('list:$key');
    if (s == null) return null;
    try {
      return jsonDecode(s) as List<dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveList(String key, List<dynamic> items) async {
    final keys = (_p.getStringList('list-keys') ?? [])
      ..remove(key)
      ..add(key);
    while (keys.length > _maxLists) {
      await _p.remove('list:${keys.removeAt(0)}');
    }
    await _p.setString('list:$key', jsonEncode(items));
    await _p.setStringList('list-keys', keys);
  }

  /// Forgets positions and recent items of one server (another user signed in on this device).
  Future<void> forgetServer(String server) async {
    for (final k in (_p.getStringList('list-keys') ?? []).where((k) => k.startsWith('$server|')).toList()) {
      await _p.remove('list:$k');
    }
    for (final k in _p.getKeys().where((k) => k.startsWith('pos:server:$server:')).toList()) {
      await _p.remove(k);
    }
    await _set('recent', jsonEncode(recent.where((r) => r['item']['source']?['server'] != server).toList()));
  }
}

/// How one subtitle line is drawn. Subtitle 1 and subtitle 2 each have their own, so two languages can sit in
/// different places and looks (e.g. the original at the bottom, a translation at the top).
class SubStyle {
  bool top; // anchored to the top edge instead of the bottom
  double offset; // distance from that edge, as a fraction of the video height (0..0.45)
  double size; // relative font size (1 = normal)
  int color; // ARGB
  String background; // outline, box, none
  bool bold;

  SubStyle({
    this.top = false,
    this.offset = 0.06,
    this.size = 1,
    this.color = 0xFFFFFFFF,
    this.background = 'outline',
    this.bold = false,
  });

  Map<String, dynamic> toJson() => {
    'top': top,
    'offset': offset,
    'size': size,
    'color': color,
    'background': background,
    'bold': bold,
  };

  factory SubStyle.fromJson(Map<String, dynamic> j, SubStyle d) => SubStyle(
    top: j['top'] ?? d.top,
    offset: (j['offset'] as num?)?.toDouble() ?? d.offset,
    size: (j['size'] as num?)?.toDouble() ?? d.size,
    color: j['color'] ?? d.color,
    background: j['background'] ?? d.background,
    bold: j['bold'] ?? d.bold,
  );

  static SubStyle defaults(int n) =>
      n == 1 ? SubStyle() : SubStyle(top: true, size: 0.9, color: 0xFFFFE082); // second: top, yellow
}

extension SubStyles on AppSettings {
  SubStyle subStyle(int n) {
    final s = _p.getString('subStyle$n');
    return s == null ? SubStyle.defaults(n) : SubStyle.fromJson(jsonDecode(s), SubStyle.defaults(n));
  }

  Future<void> setSubStyle(int n, SubStyle v) => _set('subStyle$n', jsonEncode(v.toJson()));
}
