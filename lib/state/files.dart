// The files on the server of the person who is signed in: the folder that is open, in the order they chose, and what
// can be done with it. The pages draw this and say what happened.
import 'package:flutter/foundation.dart';

import '../core/api.dart';
import '../core/problem.dart';
import '../core/settings.dart';
import 'downloads.dart';
import 'place.dart';
import 'selection.dart';

enum SortBy {
  name('Name'),
  size('Size'),
  modified('Modified');

  final String label;
  const SortBy(this.label);
}

/// A folder on the server, or one inside an archive.
class Folder {
  final String path; // on the server, or inside the archive ('.' = its top)
  final String? archive;
  const Folder(this.path, [this.archive]);

  static List<String> _split(String p) => p.split('/').where((s) => s.isNotEmpty && s != '.').toList();

  bool get top => path == '/';
  String get name => path == '.' ? archive!.split('/').last : path.split('/').last;

  /// Its address: files / Series / Season 1, or files / Backup / photos.zip / ! / 2026.
  List<String> get address => [
    'files',
    if (archive case final a?) ...[..._split(a), Place.inArchive],
    ..._split(path),
  ];

  /// The way from the top folder to an address (without "files").
  static List<Folder> way(List<String> at) {
    final way = [const Folder('/')];
    for (final name in at) {
      final Folder(:path, :archive) = way.last;
      if (archive != null) {
        way.add(Folder(path == '.' ? name : '$path/$name', archive));
      } else if (name == Place.inArchive && FileEntry(name: path, path: path).isArchive) {
        way.last = Folder('.', path);
      } else {
        way.add(Folder(joined(path, name)));
      }
    }
    return way;
  }
}

String joined(String folder, String name) => folder == '/' ? '/$name' : '$folder/$name';
String parentOf(String path) => path.lastIndexOf('/') <= 0 ? '/' : path.substring(0, path.lastIndexOf('/'));

/// What a download says about a file: how far it is (-1: can't be told; null: complete), and whether it is in the cloud.
typedef FileStatus = ({String? job, int? percent, bool cloud});

/// What brings the deleted ones back, what went wrong, and those the trash can't take.
typedef Binned = ({List<String> ids, List<String> failed, List<FileEntry> stuck});

/// What was moved, from and to, and what went wrong with the others.
typedef Moved = ({List<(String, String)> done, List<String> failed});

class Files extends ChangeNotifier {
  final Downloads downloads; // of the same person: what is still arriving, and the free space
  final Place place;
  final selection = Selection();
  final _cache = <String, List<FileEntry>>{}; // shown at once, then refreshed, so browsing never waits
  final _s = AppSettings.instance;

  late List<Folder> way = Folder.way(place.inside('files'));
  List<FileEntry>? _entries, _shown;
  Map<String, FileStatus> _status = const {};
  String? _query;
  Space? _space;
  bool _lost = false, _closed = false;

  String error = '';
  bool fresh = false; // the server has answered for this folder

  /// Cut or copied, to be pasted into any folder.
  List<FileEntry> clip = const [];
  bool cut = false;

  Files(this.downloads, this.place);

  Api get api => downloads.api;
  Folder get here => way.last;
  bool get readOnly => here.archive != null;

  /// All of the open folder, folders first, by name; null until it is known.
  List<FileEntry>? get entries => _entries;

  void start() {
    place.addListener(_moved);
    downloads.addListener(_follow);
    Api.filesChanged.addListener(load); // downloads finishing, files changed elsewhere
    _s.addListener(_looked);
    _follow();
    load();
  }

  @override
  void dispose() {
    _closed = true;
    _s.removeListener(_looked);
    Api.filesChanged.removeListener(load);
    downloads.removeListener(_follow);
    place.removeListener(_moved);
    selection.dispose();
    super.dispose();
  }

  // ---- what is shown ----

  /// What stands in the search field; null while there is none.
  String? get query => _query;
  set query(String? q) {
    _query = q;
    _changed();
  }

  SortBy get by => SortBy.values.asNameMap()[_s.filesSort] ?? SortBy.name;
  bool get down => _s.filesDown;

  /// The same again turns the order round. Sizes and dates start with the largest and the newest.
  void sort(SortBy next) {
    _s.filesDown = next == by ? !down : next != SortBy.name;
    _s.filesSort = next.name;
    _changed();
  }

  /// As cards instead of a list. It can be changed in Settings, too.
  bool get grid => _s.filesGrid;
  set grid(bool v) => _s.filesGrid = v;
  late bool _grid = grid;

  void _looked() {
    if (_grid == grid) return;
    _grid = grid;
    _changed();
  }

  /// What the search found, in the chosen order.
  List<FileEntry>? get shown => _shown ??= _entries == null ? null : _arranged(_entries!);

  List<FileEntry> _arranged(List<FileEntry> es) {
    final q = _query?.trim().toLowerCase() ?? '';
    final found = es.where((e) => q.isEmpty || e.name.toLowerCase().contains(q)).toList();
    return by == SortBy.name && !down ? found : (found..sort((a, b) => inOrder(a, b, by, down)));
  }

  /// By name, folders come first. By size they come last, because they have none. By date everything is mixed: what just
  /// arrived is on top, whatever it is.
  static int inOrder(FileEntry a, FileEntry b, SortBy by, bool down) {
    if (by != SortBy.modified && a.dir != b.dir) return a.dir == (by == SortBy.name) ? -1 : 1;
    final c = switch (by) {
      SortBy.name => byName(a.name, b.name),
      SortBy.size => a.dir ? 0 : a.size.compareTo(b.size),
      SortBy.modified => (a.modTime ?? DateTime(0)).compareTo(b.modTime ?? DateTime(0)),
    };
    return c == 0 ? byName(a.name, b.name) : (down ? -c : c);
  }

  FileEntry entry(String path) => _entries!.firstWhere((e) => e.path == path);
  List<FileEntry> get chosen => (shown ?? []).where((e) => selection.has(e.path)).toList();
  FileStatus? statusOf(FileEntry e) => e.archive == null ? _status[e.path] : null;
  bool isCut(FileEntry e) => cut && clip.any((c) => c.path == e.path);

  void _changed() {
    if (_closed) return;
    _shown = null;
    selection.show([for (final e in shown ?? const <FileEntry>[]) e.path]);
    notifyListeners();
  }

  /// What Back closes before it leaves the folder. False when there is nothing of the kind.
  bool close() {
    if (selection.picking) {
      selection.clear();
    } else if (_query != null) {
      query = null;
    } else {
      return false;
    }
    return true;
  }

  // ---- following the server and the person ----

  // Per server and user: a shared device never shows one person's folders to another.
  String _key(Folder p) => '${api.server.url}|${api.server.user}|files|${p.archive}|${p.path}';

  // The folder as it was last time (saved between visits), shown until the server answers.
  List<FileEntry>? _saved(Folder p) =>
      _s.savedList(_key(p))?.map((e) => FileEntry.fromJson(e, archive: p.archive)).toList();

  Future<void> load() async {
    final h = here;
    error = '';
    _entries = _cache[_key(h)] ?? _saved(h) ?? _entries;
    _changed();
    try {
      final es = h.archive == null ? await api.list(h.path) : await api.listArchive(h.archive!, h.path);
      if (_closed) return; // also after signing out: nothing may be saved any more
      es.sort((a, b) => inOrder(a, b, SortBy.name, false));
      _cache[_key(h)] = es;
      _s.saveList(_key(h), [for (final e in es.take(500)) e.toJson()]);
      downloads.loadSpace(now: true);
      if (here != h) return; // the person moved on meanwhile
      _entries = es;
      fresh = true;
    } catch (e) {
      if (_closed || here != h) return;
      _entries ??= [];
      error = explain(e).text;
    }
    _changed();
  }

  // The place changed: by a tap here, or by Back, Forward or an address.
  void _moved() {
    final at = place.inside('files');
    if (place.section != 'files' && selection.picking) selection.clear();
    if (listEquals(at, here.address.sublist(1))) {
      if (place.found != null) {
        _query = null; // it could hide what is looked for
        fresh = false;
        load();
      }
      return;
    }
    selection.clear();
    _query = null;
    way = Folder.way(at);
    _entries = null;
    fresh = false;
    load();
  }

  void _follow() {
    final now = <String, FileStatus>{};
    for (final d in downloads.list ?? const <Download>[]) {
      if (d.path.isEmpty) continue;
      final had = now[d.path];
      if (d.kind == 'copy') {
        if (d.finished) now[d.path] = (job: had?.job, percent: had?.percent, cloud: true);
      } else if (!d.over) {
        final p = d.progress;
        now[d.path] = (job: d.id, percent: p == null ? -1 : (p * 100).floor(), cloud: had?.cloud ?? false);
      }
    }
    if (_lost && !downloads.lost) load(); // the server is back
    if (_lost == downloads.lost && _space == downloads.space && mapEquals(now, _status)) return;
    _lost = downloads.lost;
    _space = downloads.space;
    _status = now;
    _changed();
  }

  /// The download a file is part of while it is still arriving, and its place inside that download.
  (String job, String? inside)? arriving(FileEntry e) {
    if (e.archive != null) return null;
    for (final MapEntry(:key, :value) in _status.entries) {
      if (value.job == null) continue;
      if (e.path == key) return (value.job!, null);
      if (e.path.startsWith('$key/')) return (value.job!, e.path.substring(key.length + 1));
    }
    return null;
  }

  void go(Folder p) => place.go(p.address);
  void up() => way.length > 1 ? go(way[way.length - 2]) : null;

  // ---- what people can do ----

  /// Runs [f] for each and returns what went wrong. One that fails doesn't stop the others.
  Future<List<String>> each(List<FileEntry> es, Future<void> Function(FileEntry e) f) async {
    final failed = <String>[];
    for (final e in es) {
      try {
        await f(e);
      } catch (x) {
        failed.add('${e.name}: ${explain(x).text}');
      }
    }
    Api.filesChanged.value++; // also loads this folder again
    return failed;
  }

  /// Creates a folder here and points at it.
  Future<void> newFolder(String name) async {
    await api.mkdir(joined(here.path, name));
    place.found = joined(here.path, name.split('/').first);
    fresh = false;
    Api.filesChanged.value++;
  }

  /// Moves them to the trash.
  Future<Binned> delete(List<FileEntry> es) async {
    final ids = <String>[], stuck = <FileEntry>[];
    final failed = await each(es, (e) async {
      try {
        ids.add(await api.delete(e.path));
      } on ApiError catch (x) {
        if (x.status != 422) rethrow;
        stuck.add(e);
      }
    });
    return (ids: ids, failed: failed, stuck: stuck);
  }

  Future<List<String>> deleteForGood(List<FileEntry> es) => each(es, (e) => api.delete(e.path, forever: true));

  /// Undoes [delete].
  Future<void> restore(List<String> ids) async {
    try {
      for (final id in ids) {
        await api.restore(id);
      }
    } finally {
      Api.filesChanged.value++;
    }
  }

  bool within(String folder, FileEntry e) => folder == e.path || folder.startsWith('${e.path}/');

  Future<Moved> move(List<FileEntry> es, String to) => relocate([
    for (final e in es)
      if (parentOf(e.path) != to) (e.path, joined(to, e.name)), // else already there
  ]);

  /// Moves or renames, each from one path to another. The other way round undoes it.
  Future<Moved> relocate(List<(String, String)> moves) async {
    final done = <(String, String)>[], failed = <String>[];
    for (final (from, to) in moves) {
      try {
        if (to.startsWith('$from/')) throw 'a folder can\'t be moved into itself';
        await api.move(from, to);
        done.add((from, to));
      } catch (x) {
        failed.add('${from.split('/').last}: ${explain(x).text}');
      }
    }
    Api.filesChanged.value++;
    return (done: done, failed: failed);
  }

  /// Copying next to the original makes "Film copy.mkv".
  Future<List<String>> copy(List<FileEntry> es, String to) async {
    final taken = {for (final e in to == here.path ? entries ?? await api.list(to) : await api.list(to)) e.name};
    String free(FileEntry e) {
      final dot = e.dir ? -1 : e.name.lastIndexOf('.'), stem = dot > 0 ? e.name.substring(0, dot) : e.name;
      var n = e.name;
      for (var i = 1; taken.contains(n); i++) {
        n = '$stem copy${i > 1 ? ' $i' : ''}${e.name.substring(stem.length)}';
      }
      taken.add(n);
      return n;
    }

    return each(es, (e) async {
      if (within(to, e)) throw 'a folder can\'t be copied into itself';
      await api.copy(e.path, joined(to, free(e)));
    });
  }

  void take(List<FileEntry> es, {required bool cut}) {
    clip = es;
    this.cut = cut;
    _changed();
  }
}
