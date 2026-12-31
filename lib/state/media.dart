// What can be played, folder by folder, and how far the person has got in each. The seasons of a series are one entry
// and play one after the other. The pages draw this.
import 'package:flutter/foundation.dart';

import '../core/api.dart';
import '../core/problem.dart';
import '../core/settings.dart';
import 'downloads.dart';
import 'files.dart' show joined, parentOf;
import 'place.dart';

enum MediaKind {
  all('All'),
  videos('Videos'),
  music('Music');

  final String label;
  const MediaKind(this.label);
}

/// "Mountain.Light.2023.1080p.WEB.x265-GRP" becomes "Mountain Light (2023)". Names people wrote stay as they are.
String titleOf(String name) {
  if (name.contains(' ') || !RegExp(r'[._].*[._]').hasMatch(name)) return name;
  final words = name.replaceAll(RegExp(r'[._]+'), ' ').trim();
  final year = RegExp(r'^(.+?) \(?((?:19|20)\d\d)\)?(?= |$)').firstMatch(words);
  if (year != null) return '${year[1]} (${year[2]})';
  return words.replaceFirst(
    RegExp(r' (\d{3,4}p|4k|web(-?dl|rip)?|blu-?ray|b[dr]rip|hdtv|dvdrip|[xh] ?26[45]|hevc)\b.*', caseSensitive: false),
    '',
  );
}

/// "Season 2", "S02", "Disc 1", also in "River.Stories.S02E03.1080p": what stands before it, and the part it names.
final _part = RegExp(
  r'^(?:(.*?)[^a-z0-9])??(?:(season|staffel|saison|temporada|series|disc|disk|cd)[\s._-]*|s)(\d{1,3})(?=$|[^a-z0-9]|e\d)',
  caseSensitive: false,
);

(String before, String label, int number)? partOf(String folder) {
  final m = _part.firstMatch(folder);
  if (m == null) return null;
  final n = int.parse(m[3]!), disc = const {'disc', 'disk', 'cd'}.contains(m[2]?.toLowerCase());
  return ((m[1] ?? '').replaceFirst(RegExp(r'[\s._-]+$'), ''), '${disc ? 'Disc' : 'Season'} $n', n);
}

/// "Episode 3" for "River.Stories.S01E03.1080p.mkv", null for a name without one.
String? episodeOf(String file) {
  final m = RegExp(
    r'(?:^|[^a-z0-9])s\d{1,3}[\s._-]*e(\d{1,4})(?:-?e(\d{1,4}))?(?!\d)',
    caseSensitive: false,
  ).firstMatch(file);
  if (m == null) return null;
  final a = int.parse(m[1]!);
  return m[2] == null ? 'Episode $a' : 'Episodes $a and ${int.parse(m[2]!)}';
}

/// One entry of Media: a folder with something to play, or a series with its seasons.
class MediaFolder {
  final String id; // its address: "Movies/Paper Boats (2021)"
  final String title;
  final List<({String label, List<FileEntry> files})> parts; // the label is empty for what belongs to no season
  late final files = [for (final p in parts) ...p.files]; // in the order they play
  MediaFolder(this.id, this.title, this.parts);

  /// The address of what lies in no folder.
  static const loose = '~';

  late final newest = files.map((f) => f.modTime ?? DateTime(0)).reduce((a, b) => a.isAfter(b) ? a : b);
  late final music = files.every((f) => f.isAudio);
  List<String> get address => ['media', ...id.split('/')];

  /// "2 seasons, 11 videos", "6 songs"
  String get contents {
    String many(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
    final seasons = parts.where((p) => p.label.startsWith('Season')).length;
    final songs = files.where((f) => f.isAudio).length;
    return [
      if (seasons > 1) many(seasons, 'season'),
      if (songs < files.length) many(files.length - songs, 'video'),
      if (songs > 0) many(songs, 'song'),
    ].join(', ');
  }

  static List<MediaFolder> group(List<FileEntry> media) {
    final found = <String, (String id, String title, Map<String, (int, List<FileEntry>)>)>{};
    for (final f in media) {
      final folder = parentOf(f.path), name = folder.split('/').last, up = parentOf(folder);
      var id = folder.substring(1), title = titleOf(name), label = '', order = 1 << 30;
      if (partOf(name) case (final before, final l, final n) when before.isNotEmpty || up != '/') {
        // The show is what stands before the season, else the folder around it.
        title = titleOf(before.isEmpty ? up.split('/').last : before.replaceAll(RegExp(r'[._]+'), ' ').trim());
        id = (before.isEmpty ? up : joined(up, title)).substring(1);
        (label, order) = (l, n);
      }
      if (id.isEmpty) (id, title) = (loose, 'Not in a folder');
      final (_, _, parts) = found[id.toLowerCase()] ??= (id, title, {});
      (parts[label] ??= (order, [])).$2.add(f);
    }
    return [
      for (final (id, title, parts) in found.values)
        MediaFolder(id, title, [
          for (final MapEntry(key: label, value: (_, files))
              in parts.entries.toList()..sort((a, b) => a.value.$1.compareTo(b.value.$1)))
            (label: label, files: files..sort((a, b) => byName(a.name, b.name))),
        ]),
    ]..sort((a, b) => b.newest.compareTo(a.newest));
  }
}

/// How far the person got in one file. [at] is when, in Unix milliseconds.
typedef Seen = ({int at, bool done, Duration pos, Duration total});

class Media extends ChangeNotifier {
  final Downloads downloads; // of the same person
  final Place place;
  final _s = AppSettings.instance;
  List<MediaFolder>? _all;
  Map<String, Seen> _seen = const {};
  MediaKind _kind = MediaKind.all;
  String? _query;
  String error = '';
  bool _closed = false, _open = false, _lost = false;

  Media(this.downloads, this.place);

  Api get api => downloads.api;

  void start() {
    place.addListener(_moved);
    downloads.addListener(_follow);
    Api.filesChanged.addListener(load); // new downloads appear without a refresh
    _s.addListener(_watched);
    final last = _s.savedList(_key);
    if (last != null) _all = MediaFolder.group([for (final e in last) FileEntry.fromJson(e)]);
    _watched();
    load();
  }

  @override
  void dispose() {
    _closed = true;
    _s.removeListener(_watched);
    Api.filesChanged.removeListener(load);
    downloads.removeListener(_follow);
    place.removeListener(_moved);
    super.dispose();
  }

  String get _key => '${api.server.url}|${api.server.user}|media'; // per server and user

  // Opening the page brings what was watched on other devices; leaving it ends the search.
  void _moved() {
    final open = place.section == 'media';
    if (open && !_open) _pull();
    if (!open && _query != null) query = null;
    _open = open;
  }

  void _follow() {
    if (_lost && !downloads.lost) load(); // the server is back
    _lost = downloads.lost;
  }

  void _changed() => _closed ? null : notifyListeners();

  Future<void> load() async {
    _pull();
    try {
      final l = [for (final e in (await api.call('GET', '/v1/media?limit=5000')) as List? ?? []) FileEntry.fromJson(e)];
      if (_closed) return; // also after signing out: nothing may be saved any more
      _s.saveList(_key, [for (final e in l.take(1000)) e.toJson()]);
      _all = MediaFolder.group(l);
      error = '';
    } catch (e) {
      error = explain(e).text;
    }
    _changed();
  }

  // Merges what was watched on the person's other devices, which the server keeps (see shared/watch.dart).
  Future<void> _pull() async {
    if (api.server.user.isEmpty) return;
    try {
      final p = (await api.call('GET', '/v1/prefs')) as Map<String, dynamic>? ?? {};
      if (_closed) return;
      List<Map<String, dynamic>> of(String key) => [
        for (final e in p.entries)
          if (e.key.startsWith(key) && e.value is Map) (e.value as Map).cast<String, dynamic>(),
      ];
      await _s.mergeWatched(api.server.url, of('w_'), finished: of('d_'));
    } catch (_) {} // it comes the next time
  }

  // Something was played, here or elsewhere.
  void _watched() {
    final url = api.server.url;
    final now = <String, Seen>{
      for (final MapEntry(:key, :value) in _s.finished(url).entries)
        key: (at: value, done: true, pos: Duration.zero, total: Duration.zero),
    };
    for (final r in _s.recent) {
      final src = r['item']['source'] as Map? ?? const {}, at = (r['at'] as num? ?? 0).toInt();
      if (src['server'] != url || (src['archive'] ?? '') != '' || at < (now[src['path']]?.at ?? 0)) continue;
      now['${src['path']}'] = (
        at: at,
        done: false,
        pos: Duration(milliseconds: (r['pos'] as num? ?? 0).toInt()),
        total: Duration(milliseconds: (r['dur'] as num? ?? 0).toInt()),
      );
    }
    if (mapEquals(now, _seen)) return;
    _seen = now;
    _changed();
  }

  // ---- what is shown ----

  MediaKind get kind => _kind;
  set kind(MediaKind k) {
    _kind = k;
    _changed();
  }

  /// What stands in the search field; null while there is none.
  String? get query => _query;
  set query(String? q) {
    _query = q;
    _changed();
  }

  /// Every folder with something to play, the newest first; null until it is known.
  List<MediaFolder>? get all => _all;
  bool get mixed => (_all ?? []).any((f) => f.music) && (_all ?? []).any((f) => !f.music);

  /// What the filter and the search leave: a folder counts when its name or anything in it matches.
  List<MediaFolder>? get shown {
    final q = _query?.trim().toLowerCase() ?? '';
    return _all?.where((f) {
      if (mixed && _kind != MediaKind.all && f.music != (_kind == MediaKind.music)) return false;
      return q.isEmpty || f.title.toLowerCase().contains(q) || f.files.any((e) => e.path.toLowerCase().contains(q));
    }).toList();
  }

  /// The folder that is open; null on the start page, and when there is nothing to play in it.
  MediaFolder? get open {
    final id = place.inside('media').join('/').toLowerCase();
    return _all?.where((f) => f.id.toLowerCase() == id).firstOrNull;
  }

  Seen? seen(FileEntry e) => _seen[e.path];
  bool watched(MediaFolder f) => f.files.every((e) => seen(e)?.done ?? false);

  /// How much of it was watched, 0 to 1.
  double progress(MediaFolder f) {
    double part(Seen? s) => s == null
        ? 0
        : s.done
        ? 1
        : s.total > Duration.zero
        ? s.pos.inSeconds / s.total.inSeconds
        : 0;
    return f.files.fold<double>(0, (sum, e) => sum + part(seen(e))) / f.files.length;
  }

  /// Where to go on: what was stopped last, or what comes after the last one that was finished. Null when nothing was
  /// played yet, or everything was. Songs only when one was stopped in the middle.
  int? next(MediaFolder f) {
    var last = -1, at = 0;
    for (final (i, e) in f.files.indexed) {
      if (seen(e) case final s? when s.at >= at) (last, at) = (i, s.at);
    }
    if (last < 0) return null;
    if (!seen(f.files[last])!.done) return last;
    return f.music || last + 1 >= f.files.length ? null : last + 1;
  }

  int _latest(MediaFolder f) => f.files.fold(0, (at, e) => (seen(e)?.at ?? 0) > at ? seen(e)!.at : at);

  /// Continue watching: one per folder, the last one first.
  List<(MediaFolder, int)> get going {
    final l = [
      for (final f in _all ?? const <MediaFolder>[])
        if (next(f) case final i?) (f, i),
    ];
    final at = {for (final (f, _) in l) f: _latest(f)};
    return l..sort((a, b) => at[b.$1]!.compareTo(at[a.$1]!));
  }
}
