// The files on this phone, and those on their way here from a server. Saving goes on while the app is closed, as long as
// Android lets it (core/system.dart), and picks up where it stopped, also after the app was ended.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/incoming.dart';
import '../core/servers.dart';
import '../core/settings.dart';
import '../core/system.dart';
import 'downloads.dart';

enum Saves { waiting, running, paused, failed }

/// One file on its way to this phone.
class Saving {
  final String id, server; // the server's address
  final FileEntry file;
  final String target; // where it goes; what is there so far is in target.part
  Saves state;
  String error = '', stamp; // [stamp] says whether the file on the server is still the same one
  int done = 0, total;
  double rate = 0;
  int _tries = 0;
  Timer? _again;

  Saving(this.id, this.server, this.file, this.target, {this.state = Saves.waiting, this.stamp = '', this.total = 0});

  Map<String, dynamic> toJson() => {
    'id': id,
    'server': server,
    'file': file.toJson(),
    'archive': file.archive,
    'target': target,
    'state': state.name,
    'error': error,
    'stamp': stamp,
    'total': total,
  };

  factory Saving.fromJson(Map<String, dynamic> j) => Saving(
    j['id'],
    j['server'],
    FileEntry.fromJson(j['file'], archive: j['archive']),
    j['target'],
    // It was running when the app was ended: it goes on.
    state: switch (Saves.values.asNameMap()[j['state']]) {
      Saves.paused => Saves.paused,
      Saves.failed => Saves.failed,
      _ => Saves.waiting,
    },
    stamp: j['stamp'] ?? '',
    total: j['total'] ?? 0,
  )..error = j['error'] ?? '';

  /// The same words and look as a download on the server.
  Download get row => Download(
    {
      'id': id,
      'kind': 'phone',
      'name': file.name,
      'state': switch (state) {
        Saves.waiting => 'queued',
        Saves.running => 'downloading',
        _ => state.name,
      },
      'want': state == Saves.paused ? 'paused' : 'running',
      'error': error,
      'done': done,
      'total': total,
    },
    state == Saves.running ? {'rate': rate} : null,
    rate,
  );
}

class Phone extends ChangeNotifier {
  static final instance = Phone();

  /// More at once would not be faster, but a small file needn't wait for a film.
  static const together = 3;

  /// How long to wait before trying again when the connection broke off; after the last one it is given up.
  static List<Duration> waits = [
    for (final s in [2, 5, 10, 30, 60, 60, 120, 120, 300]) Duration(seconds: s),
  ];

  final list = <Saving>[];
  List<File> files = const []; // newest first
  void Function(Saving s)? onSaved;
  Servers? _servers;
  DateTime _told = DateTime(0), _shown = DateTime(0);
  bool _working = false;
  Timer? _held; // Android waits for the network and says when it is back; after this long it is tried anyway

  /// The app's own folder (Android: `Android/data/<app>/files/Download`, visible over USB).
  static Future<Directory> dir() async {
    final d = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
    await d.create(recursive: true);
    return d;
  }

  /// Once, when the app starts: goes on with what was on its way.
  Future<void> start(Servers servers) async {
    _servers = servers..addListener(_signedOut);
    onWork = _fromAndroid;
    for (final j in AppSettings.instance.saving) {
      try {
        final s = Saving.fromJson(j), part = File('${s.target}.part');
        if (part.existsSync()) s.done = part.lengthSync();
        list.add(s);
      } catch (_) {} // one that can't be read doesn't keep the others from going on
    }
    _signedOut();
    await refresh();
    _next();
    if (!_working) rest(); // Android may have started the app only for this
  }

  Future<void> refresh() async {
    final all = (await dir()).listSync().whereType<File>().where((f) => !f.path.endsWith('.part')).toList();
    final at = {for (final f in all) f: f.statSync().modified};
    files = all..sort((a, b) => at[b]!.compareTo(at[a]!));
    notifyListeners();
  }

  // ---- what people can do ----

  Future<void> save(Server from, List<FileEntry> es) async {
    askToNotify();
    final folder = (await dir()).path;
    for (final e in es) {
      final dot = e.name.lastIndexOf('.'), stem = dot > 0 ? e.name.substring(0, dot) : e.name;
      bool taken(String p) => File(p).existsSync() || list.any((s) => s.target == p);
      var target = '$folder/${e.name}';
      for (var i = 1; taken(target); i++) {
        target = '$folder/$stem ($i)${e.name.substring(stem.length)}';
      }
      final id = '${DateTime.now().microsecondsSinceEpoch}-${list.length}';
      list.add(Saving(id, from.url, e, target, total: e.size));
    }
    _next();
  }

  void pause(Saving s) {
    s._again?.cancel();
    s._again = null;
    s.state = Saves.paused;
    s.rate = 0;
    _open[s]?.close();
    _next();
  }

  /// Goes on, or tries a failed one again.
  void resume(Saving s) {
    _go();
    s
      ..state = Saves.waiting
      ..error = ''
      .._tries = 0;
    _next();
  }

  /// Takes it off the list, with what has arrived.
  void cancel(Saving s) {
    s._again?.cancel();
    list.remove(s);
    _open[s]?.close();
    _next();
    _forget(s);
  }

  Future<void> delete(File f) async {
    await f.delete();
    await refresh();
  }

  // What arrived is only deleted when nobody writes to it any more.
  void _forget(Saving s) {
    final part = File('${s.target}.part');
    if (!_open.containsKey(s) && part.existsSync()) part.deleteSync();
  }

  /// The person signed out there: what was on its way was theirs.
  void forget(String server) => list.where((s) => s.server == server).toList().forEach(cancel);

  void _signedOut() {
    for (final url in {for (final s in list) s.server}) {
      if (_servers!.list.every((s) => s.url != url || s.token.isEmpty)) forget(url);
    }
  }

  // "Pause" in the notification, Android ending the work, or the network being back.
  void _fromAndroid(String what) {
    if (what == 'pause' && list.any((s) => s.state == Saves.running || s.state == Saves.waiting)) {
      notify('saving', 'Saving is paused', 'Tap to open GetALoad and go on.', open: 'downloads');
    }
    if (what == 'go') _go();
    if (what == 'wait') _held = Timer(const Duration(minutes: 5), _go);
    for (final s in [...list]) {
      if (what == 'pause' && s.state != Saves.failed) pause(s);
      if (what == 'wait' && s.state == Saves.running) {
        s
          ..state = Saves.waiting
          ..error = 'Waiting for the network.';
        _open[s]?.close();
      }
    }
    _next();
  }

  void _go() {
    _held?.cancel();
    _held = null;
    for (final s in list) {
      s._again?.cancel();
      s._again = null;
    }
    _next();
  }

  // ---- saving ----

  final _open = <Saving, Api>{}; // those that write to their file now, and their connection

  void _next() {
    for (final s in [...list]) {
      if (_held != null || _open.length >= together) break;
      if (s.state == Saves.waiting && s._again == null && !_open.containsKey(s)) unawaited(_run(s));
    }
    _changed(true);
  }

  Future<void> _run(Saving s) async {
    final from = _servers?.list.where((x) => x.url == s.server).firstOrNull;
    if (from == null) return;
    final api = _open[s] = Api(from);
    s
      ..state = Saves.running
      ..error = '';
    bool going() => s.state == Saves.running && list.contains(s);
    var mark = DateTime.now(), before = -1;
    try {
      final all = await api.downloadTo(
        s.file,
        s.target,
        s.stamp,
        began: (stamp) {
          s.stamp = stamp;
          _remember();
        },
        progress: (got, total) {
          final now = DateTime.now(), ms = now.difference(mark).inMilliseconds;
          if (before < 0) before = got;
          if (ms >= 1000) {
            final r = (got - before) * 1000 / ms;
            s.rate = s.rate == 0 ? r : s.rate * 0.7 + r * 0.3;
            (mark, before) = (now, got);
            s._tries = 0; // it works again
          }
          s.done = got;
          if (total > 0) s.total = total;
          _changed();
          return going();
        },
      );
      if (all && list.remove(s)) {
        await refresh();
        onSaved?.call(s);
      } else if (all) {
        File(s.target).deleteSync(); // cancelled with the last piece
      }
    } catch (x) {
      if (going()) _broke(s, x);
    } finally {
      api.close();
      _open.remove(s);
      if (!list.contains(s)) _forget(s); // cancelled meanwhile
      s.rate = 0;
    }
    _next();
  }

  void _broke(Saving s, Object x) {
    final lost =
        x is SocketException ||
        x is HttpException ||
        x is TimeoutException ||
        x is ApiError && (x.status >= 500 || x.status == 0 && !x.message.contains('ertificate'));
    if (lost && s._tries < waits.length) {
      s
        ..state = Saves.waiting
        ..error = 'The connection broke off. Trying again…'
        .._again = Timer(waits[s._tries++], () {
          s._again = null;
          _next();
        });
      return;
    }
    s
      ..state = Saves.failed
      ..error = lost
          ? "Can't reach your server."
          : x is FileSystemException && x.osError?.errorCode == 28
          ? 'This phone is full.'
          : x is ApiError && x.status == 404
          ? "It isn't on the server any more."
          : x is ApiError && x.status == 401
          ? 'Sign in to this server again, then try once more.'
          : '$x';
  }

  // ---- telling ----

  void _remember() => AppSettings.instance.saving = [for (final s in list) s.toJson()];

  // Progress comes many times a second: the page hears of it four times, Android once. [now]: something else changed.
  void _changed([bool now = false]) {
    final t = DateTime.now();
    if (now) _remember();
    if (now || t.difference(_told) > const Duration(milliseconds: 250)) {
      _told = t;
      notifyListeners();
    }
    if (!now && t.difference(_shown) < const Duration(seconds: 1)) return;
    _shown = t;
    final going = list.where((s) => s.state == Saves.running || s.state == Saves.waiting).toList();
    if (going.isEmpty) {
      if (_working) rest();
      _working = false;
      return;
    }
    _working = true;
    final done = going.fold(0, (n, s) => n + s.done), total = going.fold(0, (n, s) => n + s.total);
    final rate = going.fold<double>(0, (n, s) => n + s.rate);
    keepRunning(
      going.length == 1 ? going.single.file.name : 'Saving ${going.length} files',
      [
        if (total > 0) '${(done * 100 / total).floor()}%',
        if (_held != null || rate == 0 && going.any((s) => s._again != null)) 'waiting for the network',
        ?timeLeft(total - done, rate),
      ].join(' · '),
      total > 0 ? (done * 100 / total).floor().clamp(0, 100) : -1,
    );
  }
}
