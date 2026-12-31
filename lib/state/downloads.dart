// The downloads on the server of the person who is signed in, with live progress from /v1/events. The page, the details,
// the number in the navigation and the browser's tab title all show this one list.
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/problem.dart';
import '../core/settings.dart';

enum Filter {
  all('All'),
  active('Active'),
  waiting('Waiting'),
  attention('Needs attention'),
  finished('Finished');

  final String label;
  const Filter(this.label);
}

/// One download as the server reports it, with its progress of this second while it runs.
class Download {
  final Map<String, dynamic> _j;
  final Map<String, dynamic>? _live;
  final double _pace; // the speed, smoothed for the time left
  const Download(this._j, [this._live, this._pace = 0]);

  String get id => _j['id'];
  String get kind => _j['kind'] ?? ''; // web, video, torrent, copy (to a cloud)
  String get source => _j['source'] ?? '';
  String get name => (_j['name'] as String?)?.isNotEmpty == true ? _j['name'] : source;
  String get infohash => _j['infohash'] ?? '';
  String get state => _j['state'] ?? '';
  num get done => _live?['done'] ?? _j['done'] ?? 0;
  num get total => _live?['total'] ?? _j['total'] ?? 0; // not positive: unknown
  num get rate => _live?['rate'] ?? 0;
  int get peers => _live?['peers'] ?? 0;
  int get priority => _j['priority'] ?? 0;
  bool get running => _live != null;
  bool get playsWhileDownloading => _j['mode'] == 'stream';
  DateTime get added => _time(_j['created']);
  DateTime get changed => _time(_j['updated']);
  static DateTime _time(Object? s) => DateTime.fromMillisecondsSinceEpoch(((s ?? 0) as int) * 1000);

  /// Its place in the person's files, like "/Series/one.mkv"; empty before the server knows it.
  String get path => (_j['path'] as String?)?.isNotEmpty == true ? '/${_j['path']}' : '';
  FileEntry get file => FileEntry(name: path.split('/').last, path: path);
  bool get playable => file.isVideo || file.isAudio;

  bool get finished => state == 'done';
  bool get sharing => state == 'seeding';
  bool get failed => state == 'failed';
  bool get paused => !finished && !sharing && !failed && _j['want'] == 'paused';
  bool get waiting => state == 'queued' && !paused;
  bool get over => finished || sharing;

  Filter get group => over
      ? Filter.finished
      : failed
      ? Filter.attention
      : waiting || paused
      ? Filter.waiting
      : Filter.active;

  /// The same words everywhere.
  String get label => switch (state) {
    'done' => kind == 'copy' ? 'Copied' : 'Finished',
    'seeding' => 'Sharing',
    'failed' => 'Failed',
    _ when paused => 'Paused',
    'queued' => 'Waiting for a free slot',
    'probing' => 'Checking the link',
    'metadata' => 'Getting details',
    'checking' => 'Checking files',
    'extracting' => 'Unpacking',
    'uploading' => 'Uploading',
    _ => 'Downloading',
  };

  Problem? get problem => (_j['error'] ?? '') == '' ? null : explain(_j['error']);

  /// Why a running torrent is slow.
  String get hint => _live?['hint'] ?? '';

  /// 0 to 1, or null when it can't be told.
  double? get progress => total > 0 ? (done / total).clamp(0, 1).toDouble() : null;
  String? get left => state == 'downloading' && running ? timeLeft(total - done, _pace) : null;

  /// When a failed one tries again by itself, in words.
  String? retries([DateTime? now]) {
    final at = _j['retryAt'];
    if (at == null) return null;
    // The server waits 10 minutes at most; more only means that the two clocks differ.
    final s = min(_time(at).difference(now ?? DateTime.now()).inSeconds, 600);
    return s <= 0
        ? 'Trying again now.'
        : s < 60
        ? 'Trying again in less than a minute.'
        : 'Trying again in ${(s / 60).round()} min.';
  }

  /// What stands under the name.
  String get status {
    final p = progress;
    return [
      if (failed || waiting)
        [problem?.text ?? label, ?retries()].join(' ')
      else ...[
        if (state != 'downloading' || p == null) label,
        if (!over && p != null) '${(p * 100).floor()}%',
        if (over && total > 0)
          fmtBytes(total)
        else if (p != null)
          '${fmtBytes(done)} of ${fmtBytes(total)}'
        else if (done > 0)
          fmtBytes(done),
        if (rate > 0) '${fmtBytes(rate)}/s',
        ?left,
        if (finished) when(changed),
        ?problem?.text, // finished, but e.g. an archive could not be unpacked
        if (rate == 0 && hint.isNotEmpty) hint,
      ],
    ].join(' · ');
  }
}

class Downloads extends ChangeNotifier {
  final Server server;
  late final Api api = Api(server);

  /// How many are being downloaded now, for the navigation.
  final active = ValueNotifier<int>(0);

  List<Map<String, dynamic>>? _jobs;
  Map<String, Map<String, dynamic>> _live = {};
  final _pace = <String, double>{};
  Set<String> _clearing = {}; // cleared, and can still be undone
  Timer? _clear;
  Filter _filter = Filter.all;
  bool _closed = false;

  String error = ''; // why there is no list
  Space? space; // on the server's disk
  bool get hasTrash => space?.trash != null; // deleted files can come back
  DateTime _spaceAt = DateTime(0);
  DateTime? heardAt;
  bool lost = false; // the server can't be reached, for long enough to say so

  /// Told about each one that has just become ready.
  void Function(Download d)? onReady;
  bool _answered = false; // the list is the server's, not last time's

  StreamSubscription? _sub;
  Timer? _retry, _quiet, _failing;
  Timer? _refresh; // catches what progress events miss: jobs added elsewhere, or failing before they ever run

  Downloads(this.server);

  void start() {
    _jobs = AppSettings.instance.savedList(_key)?.cast<Map<String, dynamic>>(); // last time's list, at once
    load();
    _listen();
    _refresh = Timer.periodic(const Duration(seconds: 10), (_) => load());
  }

  @override
  void dispose() {
    _closed = true;
    for (final t in [_retry, _refresh, _quiet, _failing, _clear]) {
      t?.cancel();
    }
    _sub?.cancel();
    api.close();
    active.dispose();
    super.dispose();
  }

  String get _key => '${server.url}|${server.user}|jobs'; // per server and user

  /// All of them, newest first; null until the server answered.
  List<Download>? get list => _list ??= _jobs == null
      ? null
      : [
          for (final j in _jobs!)
            if (!_clearing.contains(j['id'])) Download(j, lost ? null : _live[j['id']], _pace[j['id']] ?? 0),
        ];
  List<Download>? _list;

  Download? find(String id) => list?.where((d) => d.id == id).firstOrNull;
  int count(Filter f) => list?.where((d) => f == Filter.all || d.group == f).length ?? 0;
  num get rate => list?.fold<num>(0, (sum, d) => sum + d.rate) ?? 0;

  Filter get filter => _filter;
  set filter(Filter f) {
    _filter = f;
    _changed();
  }

  /// "4 active · 25.5 MB/s · 924 GB free"
  String get summary =>
      [if (active.value > 0) '${active.value} active', if (rate > 0) '${fmtBytes(rate)}/s', ?space?.text].join(' · ');

  /// The browser's tab title: "43% · 4 downloads", or the name of the app while nothing runs.
  String get title {
    final now = [...?list?.where((d) => d.group == Filter.active)], sized = now.where((d) => d.total > 0);
    if (now.isEmpty) return 'GetALoad';
    final done = sized.fold<num>(0, (s, d) => s + d.done), total = sized.fold<num>(0, (s, d) => s + d.total);
    return [
      if (total > 0) '${(done * 100 / total).floor()}%',
      now.length == 1 ? '1 download' : '${now.length} downloads',
    ].join(' · ');
  }

  void _changed() {
    if (_closed) return;
    _list = null;
    active.value = count(Filter.active);
    notifyListeners();
  }

  // The server answered, or sent progress (every second, also when nothing runs).
  void _heard() {
    heardAt = DateTime.now();
    _failing?.cancel();
    _failing = null;
    _quiet?.cancel();
    _quiet = Timer(const Duration(seconds: 15), () {
      _trouble();
      load();
    });
    lost = false;
  }

  // No answer. Short gaps are normal (Wi-Fi to mobile data), so it is said once it lasts.
  void _trouble() => _failing ??= Timer(const Duration(seconds: 5), () {
    lost = true;
    _changed();
  });

  Future<void> load() async {
    try {
      final j = await api.jobs();
      if (_closed) return; // also after signing out: nothing may be saved any more
      _heard();
      AppSettings.instance.saveList(_key, j.take(200).toList());
      final before = {
        if (_answered)
          for (final x in _jobs!) x['id']: Download(x).over,
      };
      _answered = true;
      _jobs = j;
      error = '';
      _changed();
      for (final x in j) {
        final d = Download(x);
        if (before[d.id] == false && d.over) onReady?.call(d);
      }
      loadSpace();
    } catch (e) {
      if (_closed) return;
      if (e is ApiError && e.status == 401) _refresh?.cancel(); // a dead token: stop asking until signed in again
      _trouble();
      if (_jobs == null) error = explain(e).text;
      _changed();
    }
  }

  // Once a minute is enough while things download; [now]: files were moved or deleted.
  Future<void> loadSpace({bool now = false}) async {
    final t = DateTime.now();
    if (!now && t.difference(_spaceAt) < const Duration(minutes: 1)) return;
    _spaceAt = t;
    try {
      space = await api.space();
      _changed();
    } catch (_) {} // the list works without it
  }

  // Progress only covers running jobs; when that set changes (one finished or started), reload the list.
  void _listen() {
    _sub = api.progress().listen(
      (p) {
        _heard();
        final live = {for (final x in p) x['id'] as String: x};
        _pace.removeWhere((id, _) => !live.containsKey(id));
        for (final MapEntry(key: id, value: x) in live.entries) {
          final rate = ((x['rate'] ?? 0) as num).toDouble();
          _pace[id] = (_pace[id] ?? rate) * 0.9 + rate * 0.1;
        }
        final changed = !setEquals(live.keys.toSet(), _live.keys.toSet());
        _live = live;
        _changed();
        if (changed) {
          load();
          Api.filesChanged.value++; // one started or finished: Media and Files show it without a refresh
        }
      },
      onError: (e) => e is ApiError && e.status == 401 ? null : _reconnect(), // a dead token: stop trying
      onDone: _reconnect,
      cancelOnError: true,
    );
  }

  void _reconnect() {
    if (_closed) return;
    _trouble();
    _retry = Timer(const Duration(seconds: 3), () {
      load();
      _listen();
    });
  }

  // ---- what people can do; errors go to the caller ----

  Future<void> _act(Iterable<Future<dynamic> Function()> steps) async {
    try {
      for (final step in steps) {
        await step();
      }
    } finally {
      await load(); // also when one failed: the others are done
      Api.filesChanged.value++;
    }
  }

  Future<void> _post(Download d, String what) => _act([() => api.call('POST', '/v1/jobs/${d.id}/$what')]);
  Future<void> pause(Download d) => _post(d, 'pause');
  Future<void> resume(Download d) => _post(d, 'resume'); // also tries a failed one again, now
  Future<void> verify(Download d) => _post(d, 'recheck');

  Future<void> playWhileDownloading(Download d, bool on) => _act([
    () => api.call('PUT', '/v1/jobs/${d.id}/mode', {'mode': on ? 'stream' : 'standard'}),
  ]);

  static const already = 'Already in your downloads.';

  /// Adds them one after another. Returns what went wrong, by the place in [bodies]; [known] is the download that was
  /// already there. What was added shows up in the list, so success needs no message.
  Future<Map<int, ({String text, String known})>> add(List<Map<String, dynamic>> bodies) async {
    final before = {for (final d in list ?? <Download>[]) d.id};
    final failed = <int, ({String text, String known})>{};
    for (final (i, b) in bodies.indexed) {
      try {
        // The server knows a torrent again and answers with the download that is already there.
        final job = await api.call('POST', '/v1/jobs', b);
        if (before.contains(job?['id'])) failed[i] = (text: already, known: job['id']);
      } catch (e) {
        failed[i] = (text: explain(e).text, known: '');
      }
    }
    if (failed.length < bodies.length) _filter = Filter.all; // so the new one is seen
    await load();
    return failed;
  }

  /// Puts a waiting one before all others.
  Future<void> startNext(Download d) => _act([
    () => api.call('PUT', '/v1/jobs/${d.id}/priority', {
      'priority': (list ?? []).map((x) => x.priority).fold(0, max) + 1,
    }),
  ]);

  Future<void> remove(Download d, {required bool files}) =>
      _act([() => api.call('DELETE', '/v1/jobs/${d.id}?deleteFiles=$files')]);

  /// What "Pause all" is about; without any, what "Resume all" is about.
  List<Download> get pausable => [...?list?.where((d) => !d.over && !d.failed && !d.paused)];
  List<Download> get paused => [...?list?.where((d) => d.paused)];
  Future<void> pauseAll() => _act([for (final d in pausable) () => api.call('POST', '/v1/jobs/${d.id}/pause')]);
  Future<void> resumeAll() => _act([for (final d in paused) () => api.call('POST', '/v1/jobs/${d.id}/resume')]);

  /// How long the message with Undo stays.
  static const undoFor = Duration(seconds: 6);

  /// Takes the finished ones out of the list; the files stay. They are only gone on the server when nobody undid it, so
  /// closing the app in between keeps them. Torrents that are still shared stay.
  int clearFinished(void Function(Object error) onError) {
    _commitClear(onError); // of the time before
    _clearing = {...?list?.where((d) => d.finished).map((d) => d.id)};
    // A little longer than the message: Undo works as long as it can be seen.
    _clear = Timer(undoFor + const Duration(seconds: 1), () => _commitClear(onError));
    _changed();
    return _clearing.length;
  }

  void undoClear() {
    _clear?.cancel();
    _clearing = {};
    _changed();
  }

  void _commitClear(void Function(Object error) onError) {
    _clear?.cancel();
    final ids = _clearing;
    if (ids.isEmpty) return;
    _act([for (final id in ids) () => api.call('DELETE', '/v1/jobs/$id?deleteFiles=false')])
        .catchError(onError)
        .whenComplete(() {
          if (!identical(ids, _clearing)) return; // cleared again meanwhile
          _clearing = {};
          _changed();
        });
  }
}
