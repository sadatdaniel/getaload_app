// What the player plays, independent of where it comes from: a server file, a file on the phone, or
// later a stream from a plugin (Stremio-style addons). New sources only have to build a Playable.
import '../core/api.dart';
import 'subtitles.dart';

class SubtitleSource {
  final String url, title, language;
  const SubtitleSource(this.url, {this.title = '', this.language = ''});
  Map<String, dynamic> toJson() => {'url': url, 'title': title, 'language': language};
  factory SubtitleSource.fromJson(Map<String, dynamic> j) =>
      SubtitleSource(j['url'], title: j['title'] ?? '', language: j['language'] ?? '');
}

class Playable {
  /// Stable key for the resume position, e.g. "server:https://x:8080:/Movies/a.mkv" or "file:/path".
  final String id;
  final String title;

  /// http(s), file:// or anything mpv opens.
  final String url;

  /// Extra request headers (cookies, referer) some sources need.
  final Map<String, String> headers;

  /// Fetch through this server's pinned connection (the local proxy) instead of directly.
  final Server? via;
  final List<SubtitleSource> subtitles;

  /// Where it came from, to rebuild it later (signed links expire), e.g. {server: url, path: /a.mkv, archive: ""}.
  final Map<String, String> source;

  const Playable({
    required this.id,
    required this.title,
    required this.url,
    this.headers = const {},
    this.via,
    this.subtitles = const [],
    this.source = const {},
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'headers': headers,
    'via': via?.url,
    'subtitles': subtitles.map((s) => s.toJson()).toList(),
    'source': source,
  };

  /// [servers] resolves `via` back to a saved server; signed links expire, so callers re-sign server files.
  factory Playable.fromJson(Map<String, dynamic> j, List<Server> servers) => Playable(
    id: j['id'],
    title: j['title'],
    url: j['url'],
    headers: (j['headers'] as Map? ?? {}).cast<String, String>(),
    via: servers.where((s) => s.url == j['via']).firstOrNull,
    subtitles: [for (final s in (j['subtitles'] as List? ?? [])) SubtitleSource.fromJson(s)],
    source: (j['source'] as Map? ?? {}).cast<String, String>(),
  );
}

/// A video's subtitle files: those named after it in the same folder or in a "Subs" folder there, and everything in
/// "Subs" when it is the only video.
Future<List<SubtitleSource>> subtitlesOf(Api api, FileEntry e, List<FileEntry> siblings) async {
  final subs = <SubtitleSource>[];
  Future<void> add(FileEntry s, String tag) async =>
      subs.add(SubtitleSource((await api.signedUrl(s)).toString(), title: s.name, language: languageOf(tag)));
  for (final s in siblings.where((s) => s.isSubtitle)) {
    final tag = subtitleTag(s.name, e.name);
    if (tag != null) await add(s, tag);
  }
  final dir = siblings
      .where((s) => s.dir && RegExp(r'^sub(s|titles?)?$', caseSensitive: false).hasMatch(s.name))
      .firstOrNull;
  if (dir != null && e.isVideo) {
    final alone = siblings.where((s) => s.isVideo).length == 1;
    final files = await api.list(dir.path).catchError((_) => <FileEntry>[]); // playing matters more
    for (final s in files.where((s) => s.isSubtitle)) {
      final tag = subtitleTag(s.name, e.name);
      if (tag != null || alone) await add(s, tag ?? stemOf(s.name));
    }
  }
  // "Film.en", then "Film.en.2": without the endings, which would turn them round.
  return subs..sort((a, b) => byName(stemOf(a.title), stemOf(b.title)));
}

/// A server file as a Playable, with its subtitle files.
Future<Playable> serverPlayable(Api api, FileEntry e, List<FileEntry> siblings) async {
  return Playable(
    id: 'server:${api.server.url}:${e.archive ?? ''}:${e.path}',
    title: e.name,
    url: (await api.signedUrl(e)).toString(),
    via: api.server,
    subtitles: await subtitlesOf(api, e, siblings),
    source: {'server': api.server.url, 'path': e.path, 'archive': e.archive ?? ''},
  );
}

/// The other media of the same folder, for previous/next and "play the next file". Items are built on demand
/// (signed links expire), so a long folder costs nothing until it is played.
class Playlist {
  final int length;
  final int index;
  final Future<Playable> Function(int i) open;
  final String Function(int i) name;
  const Playlist({required this.length, required this.index, required this.open, required this.name});
}
