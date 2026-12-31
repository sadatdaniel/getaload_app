// Client for the GetALoad /v1 API (contract: api/openapi.json in the server repo).
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'format.dart';
import 'transport.dart' if (dart.library.js_interop) 'transport_web.dart';

/// One saved server. Several can be saved; the token is per device and per server.
class Server {
  final String url; // e.g. https://203.0.113.5:8080, also the unique key
  final String token;
  final String fp; // hex SHA-256 of the certificate; empty = normal TLS verification (or plain HTTP)
  final String name;
  final String user; // who this device signed in as (empty: a server without users, signed in with a token)
  final String adminKey; // server control on this device (`getaload admin` code traded for a key); empty = none

  const Server({
    required this.url,
    required this.token,
    this.fp = '',
    required this.name,
    this.user = '',
    this.adminKey = '',
  });

  /// Has server control: an admin key, or a token without a user (a server without users).
  bool get admin => adminKey.isNotEmpty || user.isEmpty;

  /// This server as seen with the admin key, for server-wide changes (the sign-in token reaches only your own data).
  Server get asAdmin => adminKey.isEmpty ? this : copyWith(token: adminKey);

  Server copyWith({String? token, String? fp, String? name, String? user, String? adminKey}) => Server(
    url: url,
    token: token ?? this.token,
    fp: fp ?? this.fp,
    name: name ?? this.name,
    user: user ?? this.user,
    adminKey: adminKey ?? this.adminKey,
  );

  Map<String, dynamic> toJson() => {
    'url': url,
    'token': token,
    'fp': fp,
    'name': name,
    'user': user,
    'adminKey': adminKey,
  };

  factory Server.fromJson(Map<String, dynamic> j) => Server(
    url: j['url'],
    token: j['token'],
    fp: j['fp'] ?? '',
    name: j['name'] ?? j['url'],
    user: j['user'] ?? '',
    adminKey: j['adminKey'] ?? '',
  );

  static String? normalizeUrl(String s) {
    s = s.replaceAll(RegExp(r'\s'), ''); // phone keyboards add spaces after "https://"
    if (s.isEmpty) return null;
    if (!s.contains('://')) s = 'https://$s';
    final u = Uri.tryParse(s);
    if (u == null || (u.scheme != 'http' && u.scheme != 'https') || u.host.isEmpty) return null;
    return '${u.scheme}://${u.authority}';
  }
}

class ApiError implements Exception {
  final int status;
  final String message;
  ApiError(this.status, this.message);
  @override
  String toString() => message;
}

String fingerprint(List<int> der) => sha256.convert(der).toString();

/// The order people expect: numbers count as numbers, so "Episode 2" comes before "Episode 10".
int byName(String a, String b) {
  final x = a.toLowerCase(), y = b.toLowerCase();
  bool digit(String s, int i) => i < s.length && s.codeUnitAt(i) ^ 0x30 < 10;
  var i = 0, j = 0;
  while (i < x.length && j < y.length) {
    if (digit(x, i) && digit(y, j)) {
      while (digit(x, i) && x.codeUnitAt(i) == 0x30) {
        i++; // zeros in front don't count
      }
      while (digit(y, j) && y.codeUnitAt(j) == 0x30) {
        j++;
      }
      final m = i, n = j;
      while (digit(x, i)) {
        i++;
      }
      while (digit(y, j)) {
        j++;
      }
      final c = i - m != j - n ? (i - m) - (j - n) : x.substring(m, i).compareTo(y.substring(n, j)); // longer is larger
      if (c != 0) return c;
    } else {
      final c = x.codeUnitAt(i++) - y.codeUnitAt(j++);
      if (c != 0) return c;
    }
  }
  final c = (x.length - i) - (y.length - j);
  return c != 0 ? c : a.compareTo(b);
}

/// A file or folder on the server, or an entry inside an archive (then [archive] is the archive's path).
class FileEntry {
  final String name, path;
  final bool dir;
  final int size;
  final DateTime? modTime;
  final String? archive;

  const FileEntry({
    required this.name,
    required this.path,
    this.dir = false,
    this.size = 0,
    this.modTime,
    this.archive,
  });

  Map<String, dynamic> toJson() => {
    'name': name,
    'path': path,
    'dir': dir,
    'size': size,
    if (modTime != null) 'modTime': modTime!.toIso8601String(),
  };

  factory FileEntry.fromJson(Map<String, dynamic> j, {String? archive}) => FileEntry(
    name: j['name'],
    path: j['path'],
    dir: j['dir'] ?? false,
    size: j['size'] ?? 0,
    modTime: _time(j['modTime']),
    archive: archive,
  );

  // Some archives have no dates and say the year 1 or 1980.
  static DateTime? _time(Object? s) {
    final t = DateTime.tryParse('${s ?? ''}')?.toLocal();
    return t != null && t.year > 1980 ? t : null;
  }

  String get ext => name.contains('.') ? name.substring(name.lastIndexOf('.') + 1).toLowerCase() : '';
  bool get isArchive =>
      !dir &&
      archive == null &&
      RegExp(r'\.(zip|7z|rar|tar|tgz|txz|tbz2|tar\.(gz|xz|bz2|zst))$').hasMatch(name.toLowerCase());
  bool get isVideo =>
      !dir && const {'mp4', 'mkv', 'webm', 'avi', 'mov', 'm4v', 'ts', 'm2ts', 'wmv', 'flv'}.contains(ext);
  bool get isAudio => !dir && const {'mp3', 'flac', 'm4a', 'aac', 'ogg', 'opus', 'wav'}.contains(ext);

  static const subtitleExts = {'srt', 'vtt', 'ass', 'ssa', 'sub'};
  bool get isSubtitle => !dir && subtitleExts.contains(ext);

  static const textExts = {
    'txt',
    'md',
    'nfo',
    'log',
    'srt',
    'vtt',
    'ass',
    'ssa',
    'json',
    'xml',
    'csv',
    'ini',
    'conf',
    'cfg',
    'yaml',
    'yml',
    'sh',
    'py',
    'js',
    'html',
    'css',
    'toml',
    'sfv',
    'm3u',
    'cue',
  };
  static const imageExts = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'};

  /// Opens in the built-in viewer (text, PDF, image).
  bool get viewable => !dir && (textExts.contains(ext) || imageExts.contains(ext) || ext == 'pdf');
}

/// Something in the trash: [entry] is what it was, and where.
typedef Deleted = ({String id, FileEntry entry, DateTime at});

/// The disk of the server, in bytes. [trash] is what the person's trash holds; null: servers before v0.9 have none.
typedef Space = ({num free, num total, num? trash});

extension SpaceLeft on Space {
  /// Under a tenth, but 50 GB are enough on any disk. The trash makes way by itself, so it counts as free.
  bool get low => total > 0 && free + (trash ?? 0) < total / 10 && free + (trash ?? 0) < 50e9;
  String get text => '${fmtBytes(free)} free';
  String get trashText => (trash ?? 0) > 0 ? '${fmtBytes(trash!)} in the trash' : '';
}

class Api {
  final Server server;
  final Transport _t;

  Api(this.server) : _t = Transport(server);

  bool _closed = false;

  void close() {
    _closed = true;
    _t.close();
  }

  Map<String, String> get _auth => {'Authorization': 'Bearer ${server.token}'};

  Uri uri(String path) => Uri.parse(server.url + path);

  Future<dynamic> call(String method, String path, [Object? body]) async {
    final headers = {..._auth, if (body != null) 'Content-Type': 'application/json'};
    final (status, text) = await _t.send(method, uri(path), headers, body == null ? null : jsonEncode(body));
    if (status >= 300) {
      var msg = 'HTTP $status';
      try {
        final e = jsonDecode(text);
        final errs = (e['errors'] as List?)?.map((x) => x['message']).join('; ');
        msg = (errs != null && errs.isNotEmpty) ? errs : (e['detail'] ?? msg);
      } catch (_) {}
      if (status == 401 && server.adminKey.isNotEmpty && server.token == server.adminKey) {
        // The admin key was taken away; the sign-in still works, so nobody is signed out.
        msg = 'This device no longer has server control (Settings, Server control).';
      } else if (status == 401) {
        msg = 'This device needs to sign in to this server again.';
        if (server.token.isNotEmpty) refused.value = server.token; // the app shows the sign-in page (see main.dart)
      }
      throw ApiError(status, msg);
    }
    return text.isEmpty ? null : jsonDecode(text);
  }

  // ---- downloads (jobs) ----

  Future<List<Map<String, dynamic>>> jobs() async =>
      ((await call('GET', '/v1/jobs')) as List? ?? []).cast<Map<String, dynamic>>();

  Future<Map<String, dynamic>> add(String source) async => (await call('POST', '/v1/jobs', {'source': source}));

  /// Live progress of running jobs: one list per second (server-sent events). Ends when the connection drops.
  Stream<List<Map<String, dynamic>>> progress() async* {
    final data = StringBuffer();
    try {
      await for (final line in _t.lines(uri('/v1/events'), _auth)) {
        if (line.startsWith('data:')) {
          data.write(line.substring(5).trim());
        } else if (line.isEmpty && data.isNotEmpty) {
          final v = jsonDecode(data.toString());
          data.clear();
          if (v is List) yield v.cast<Map<String, dynamic>>();
        }
      }
    } catch (_) {
      if (!_closed) rethrow; // closing it ourselves breaks the connection off
    }
  }

  // ---- files ----

  static String _q(String s) => Uri.encodeQueryComponent(s);
  static String _p(String s) => s.split('/').where((x) => x.isNotEmpty).map(Uri.encodeComponent).join('/');

  Future<List<FileEntry>> list(String path) async =>
      ((await call('GET', '/v1/fs?path=${_q(path)}')) as List? ?? []).map((e) => FileEntry.fromJson(e)).toList();

  Future<List<FileEntry>> listArchive(String archive, String dir) async =>
      ((await call('GET', '/v1/archive?path=${_q(archive)}&dir=${_q(dir)}')) as List? ?? [])
          .map((e) => FileEntry.fromJson(e, archive: archive))
          .toList();

  Future<void> mkdir(String path) => call('POST', '/v1/fs/mkdir', {'path': path});
  Future<void> move(String from, String to) => call('POST', '/v1/fs/move', {'from': from, 'to': to});
  Future<void> copy(String from, String to) => call('POST', '/v1/fs/copy', {'from': from, 'to': to});

  /// Moves it to the trash and returns what [restore] takes; '' when it is gone for good. The status 422 says that the
  /// trash can't take it.
  Future<String> delete(String path, {bool forever = false}) async =>
      (await call('DELETE', '/v1/fs?path=${_q(path)}${forever ? '&forever=true' : ''}'))?['trash'] ?? '';

  /// What was deleted, the last first, and how long it stays.
  Future<({int days, List<Deleted> items})> trash() async {
    final t = await call('GET', '/v1/trash');
    return (
      days: t['days'] as int,
      items: [
        for (final d in t['items'] as List)
          (id: d['id'] as String, entry: FileEntry.fromJson(d), at: DateTime.parse(d['deletedAt']).toLocal()),
      ],
    );
  }

  /// Puts it back where it was and returns its path: a new name when another file took its place.
  Future<String> restore(String id) async => (await call('POST', '/v1/trash/restore', {'id': id}))['path'];

  /// Deletes one for good, or all.
  Future<void> emptyTrash([String? id]) => call('DELETE', '/v1/trash${id == null ? '' : '?id=${_q(id)}'}');
  Future<void> toDrive(String path, {bool move = false}) => call('POST', '/v1/copy', {'path': path, 'move': move});
  Future<Space> space() async {
    final u = await call('GET', '/v1/fs/usage');
    return (free: u['free'] as num? ?? 0, total: u['total'] as num? ?? 0, trash: u['trash'] as num?);
  }

  /// The files that take the most space, largest first.
  Future<List<FileEntry>> largest() async =>
      ((await call('GET', '/v1/fs/largest')) as List? ?? []).map((e) => FileEntry.fromJson(e)).toList();

  /// A link that needs no token (for players, the browser, other apps), valid for [ttl].
  /// For an archive entry the link signs the archive and names the entry.
  /// A link to a file by its path, for players that can't send a token.
  Future<Uri> signedPath(String path, {Duration ttl = const Duration(hours: 6)}) async {
    final r = await call('POST', '/v1/fs/sign', {'path': path, 'ttlSeconds': ttl.inSeconds});
    return uri('/v1/raw/${_p(path)}?${(r['url'] as String).split('?').last}'); // the server leaves the path unescaped
  }

  Future<Uri> signedUrl(FileEntry e, {Duration ttl = const Duration(hours: 6)}) async {
    if (e.archive == null) return signedPath(e.path, ttl: ttl);
    final r = await call('POST', '/v1/fs/sign', {'path': e.archive, 'ttlSeconds': ttl.inSeconds});
    final q = (r['url'] as String).split('?').last;
    return uri('/v1/archive/raw/${_p(e.archive!)}?$q&entry=${_q(e.path)}');
  }

  /// A server file (or archive entry) in memory, for the built-in viewers (text, PDF, images).
  Future<Uint8List> fileBytes(FileEntry e) async {
    final u = e.archive == null
        ? uri('/v1/raw/${_p(e.path)}')
        : uri('/v1/archive/raw/${_p(e.archive!)}?entry=${_q(e.path)}');
    final (status, b) = await _t.bytes(u, _auth);
    if (status >= 300) throw ApiError(status, 'HTTP $status');
    return Uint8List.fromList(b);
  }

  /// Saves a server file (or archive entry) as [file] on the phone (see Transport.download). Not available on web.
  Future<bool> downloadTo(
    FileEntry e,
    String file,
    String stamp, {
    required void Function(String stamp) began,
    required bool Function(int got, int total) progress,
  }) {
    final u = e.archive == null
        ? uri('/v1/raw/${_p(e.path)}')
        : uri('/v1/archive/raw/${_p(e.archive!)}?entry=${_q(e.path)}');
    return _t.download(u, _auth, file, stamp, began: began, progress: progress);
  }

  /// Token-free link to a download's stream (works while it is still downloading).
  Future<Uri> signedJobUrl(String id) async {
    final r = await call('POST', '/v1/jobs/$id/sign');
    return uri(r['url'] as String);
  }

  /// Bumped when files on the server change (a download finished, started or was removed, a file was moved or
  /// deleted), so Media and Files reload by themselves.
  static final filesChanged = ValueNotifier<int>(0);

  /// The sign-in token the server no longer accepts: this device was signed out elsewhere (say, a lost phone).
  static final refused = ValueNotifier<String?>(null);

  static final _images = <String, Uint8List>{}; // ponytail: simple bound, an LRU if catalogs get huge

  /// An add-on poster or file, fetched by the server and passed through (the app never contacts add-ons).
  Future<Uint8List> addonFile(String url) async {
    final hit = _images[url];
    if (hit != null) return hit;
    final (status, b) = await _t.bytes(uri('/v1/addons/proxy?url=${_q(url)}'), _auth);
    if (status >= 300) throw ApiError(status, 'HTTP $status');
    if (_images.length > 300) _images.clear();
    return _images[url] = Uint8List.fromList(b);
  }

  static Future<String> probeFingerprint(String url) => Transport.probeFingerprint(url);
  static bool get canDownload => Transport.canDownload;
}

/// Links the Paste button takes from the clipboard.
bool isDownloadLink(String s) {
  s = s.trim();
  if (s.contains(RegExp(r'\s'))) return false;
  if (s.startsWith('magnet:?')) return true;
  final u = Uri.tryParse(s);
  return u != null && (u.scheme == 'http' || u.scheme == 'https') && u.host.contains('.');
}

/// Splits pasted text into links: one per line or separated by spaces.
List<String> splitLinks(String text) =>
    text.split(RegExp(r'\s+')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
